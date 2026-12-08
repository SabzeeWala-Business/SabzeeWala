import { supabase, getAdminAuthHeaders } from '../supabase';
import { BACKEND_URL } from '../config';

export function isMissingTableError(err) {
  const msg = String(err?.message || '').toLowerCase();
  const code = String(err?.code || '');
  return (
    code === '42P01' ||
    code === 'PGRST205' ||
    msg.includes('does not exist') ||
    msg.includes('schema cache') ||
    msg.includes('could not find the table')
  );
}

export function computeOrderOriginalTotal(order, orderItems = []) {
  const explicitTotal = Number(order?.total || 0);
  if (explicitTotal > 0) return Number(explicitTotal.toFixed(2));
  const itemsSum = (orderItems || []).reduce(
    (sum, item) => sum + Number(item.price || 0) * Number(item.quantity || 0),
    0
  );
  return Number((itemsSum + Number(order?.delivery_fee || 0)).toFixed(2));
}

export function computeOrderFinancialRefundStats({
  order,
  orderItems = [],
  allRefunds = [],
  walletRefundTxs = [],
}) {
  const originalOrderTotal = computeOrderOriginalTotal(order, orderItems);
  const orderIdStr = String(order?.id || '');
  const activeRefunds = (allRefunds || []).filter(
    (r) => String(r.order_id) === orderIdStr && String(r.status).toLowerCase() !== 'rejected'
  );
  const completedRefunds = activeRefunds.filter((r) => String(r.status).toLowerCase() === 'completed');
  const linkedWalletTxIds = new Set(activeRefunds.map((r) => r.wallet_transaction_id).filter(Boolean));

  const orderIdRegex = orderIdStr
    ? new RegExp(`(?:^|[^A-Za-z0-9_])${orderIdStr.replace(/[.*+?^${}()|[\\]\\\\]/g, '\\$&')}(?:$|[^A-Za-z0-9_])`)
    : null;
  const legacyWalletRefunds = (walletRefundTxs || []).filter((tx) => {
    if (linkedWalletTxIds.has(tx.id)) return false;
    if (String(tx.order_id || '') === orderIdStr) return true;
    return orderIdRegex ? orderIdRegex.test(String(tx.description || '')) : false;
  });

  const completedAmount = Number(
    (
      completedRefunds.reduce((s, r) => s + Number(r.refund_amount || 0), 0) +
      legacyWalletRefunds.reduce((s, tx) => s + Number(tx.amount || 0), 0)
    ).toFixed(2)
  );
  const pendingOrProcessingAmount = Number(
    activeRefunds
      .filter((r) => String(r.status).toLowerCase() !== 'completed')
      .reduce((s, r) => s + Number(r.refund_amount || 0), 0)
      .toFixed(2)
  );
  const committedTotal = Number((completedAmount + pendingOrProcessingAmount).toFixed(2));
  const eligibleRefundable = Math.max(0, Number((originalOrderTotal - committedTotal).toFixed(2)));

  return {
    originalOrderTotal,
    completedAmount,
    pendingOrProcessingAmount,
    committedTotal,
    eligibleRefundable,
  };
}

async function callBackendJson(path, options = {}) {
  const headers = await getAdminAuthHeaders();
  const res = await fetch(`${BACKEND_URL}${path}`, {
    ...options,
    headers: { ...headers, ...(options.headers || {}) },
  });
  const data = await res.json().catch(() => ({}));
  if (res.status === 404) {
    const e = new Error('Endpoint unavailable on deployed backend');
    e.fallbackEligible = true;
    throw e;
  }
  if (!res.ok) {
    const err = new Error(data.error || data.message || `Request failed (${res.status})`);
    err.status = res.status;
    err.data = data;
    throw err;
  }
  return data;
}

function shouldFallback(err) {
  return Boolean(err?.fallbackEligible || (!err?.status && err?.name === 'TypeError'));
}

// ---------------------------------------------------------------------------
// REVIEWS API + SUPABASE RELATIONAL FALLBACK
// ---------------------------------------------------------------------------
export async function fetchReviewsData(params = {}) {
  const qs = new URLSearchParams();
  if (params.status && params.status !== 'all') qs.set('status', params.status);
  if (params.productId && params.productId !== 'all') qs.set('productId', params.productId);
  if (params.rating && params.rating !== 'all') qs.set('rating', String(params.rating));
  if (params.q) qs.set('q', params.q);

  try {
    return await callBackendJson(`/api/admin/reviews${qs.toString() ? `?${qs}` : ''}`);
  } catch (err) {
    if (!shouldFallback(err)) throw err;
  }

  const [revRes, prodRes, userRes, ordRes] = await Promise.all([
    supabase.from('reviews').select('*').order('created_at', { ascending: false }).limit(500),
    supabase.from('products').select('id, name, image_url, status').order('name', { ascending: true }),
    supabase.from('users').select('id, full_name, mobile'),
    supabase.from('orders').select('id, order_number, total, created_at, order_status'),
  ]);

  if (revRes.error) {
    if (isMissingTableError(revRes.error)) {
      return {
        success: true,
        tableMissing: true,
        table: 'reviews',
        reviews: [],
        products: prodRes.data || [],
      };
    }
    throw revRes.error;
  }

  const prodMap = new Map((prodRes.data || []).map((p) => [String(p.id), p]));
  const userMap = new Map((userRes.data || []).map((u) => [String(u.id), u]));
  const orderMap = new Map((ordRes.data || []).map((o) => [String(o.id), o]));

  let enriched = (revRes.data || []).map((r) => {
    const prod = prodMap.get(String(r.product_id || '')) || null;
    const usr = userMap.get(String(r.user_id || '')) || null;
    const ord = orderMap.get(String(r.order_id || '')) || null;
    return {
      ...r,
      product_name: prod?.name || r.product_name || 'Unknown Product',
      product_image: prod?.image_url || null,
      customer_name: usr?.full_name || r.customer_name || 'Customer',
      customer_phone: usr?.mobile || r.user_id || '—',
      order_number: ord?.order_number || r.order_id || null,
      order_total: ord?.total ?? null,
      order_date: ord?.created_at || null,
    };
  });

  if (params.status && params.status !== 'all') {
    enriched = enriched.filter((r) => String(r.status).toLowerCase() === params.status);
  }
  if (params.productId && params.productId !== 'all') {
    enriched = enriched.filter((r) => String(r.product_id) === String(params.productId));
  }
  if (params.rating && params.rating !== 'all') {
    enriched = enriched.filter((r) => Number(r.rating) === Number(params.rating));
  }
  if (params.q) {
    const q = params.q.toLowerCase();
    enriched = enriched.filter(
      (r) =>
        String(r.product_name || '').toLowerCase().includes(q) ||
        String(r.customer_name || '').toLowerCase().includes(q) ||
        String(r.customer_phone || '').toLowerCase().includes(q) ||
        String(r.comment || '').toLowerCase().includes(q) ||
        String(r.order_id || '').toLowerCase().includes(q)
    );
  }

  return {
    success: true,
    tableMissing: false,
    reviews: enriched,
    products: prodRes.data || [],
  };
}

export async function moderateReviewRecord(id, status, moderationNote = '') {
  try {
    return await callBackendJson(`/api/admin/reviews/${encodeURIComponent(id)}`, {
      method: 'PATCH',
      body: JSON.stringify({ status, moderationNote }),
    });
  } catch (err) {
    if (!shouldFallback(err)) throw err;
  }

  const { data, error } = await supabase
    .from('reviews')
    .update({
      status,
      moderation_note: moderationNote || null,
      moderated_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
    })
    .eq('id', id)
    .select()
    .maybeSingle();

  if (error) throw error;
  return { success: true, review: data };
}

export async function deleteReviewRecord(id) {
  try {
    return await callBackendJson(`/api/admin/reviews/${encodeURIComponent(id)}`, {
      method: 'DELETE',
    });
  } catch (err) {
    if (!shouldFallback(err)) throw err;
  }

  const { error } = await supabase.from('reviews').delete().eq('id', id);
  if (error) throw error;
  return { success: true, deletedId: id };
}

// ---------------------------------------------------------------------------
// REFUNDS API + SUPABASE RELATIONAL FALLBACK
// ---------------------------------------------------------------------------
export async function fetchRefundsData() {
  try {
    return await callBackendJson('/api/admin/refunds');
  } catch (err) {
    if (!shouldFallback(err)) throw err;
  }

  const [refRes, ordRes, itemsRes, usersRes, wtxRes] = await Promise.all([
    supabase.from('refunds').select('*').order('created_at', { ascending: false }).limit(500),
    supabase.from('orders').select('*').order('created_at', { ascending: false }).limit(500),
    supabase.from('order_items').select('*'),
    supabase.from('users').select('id, full_name, mobile, wallet_balance'),
    supabase.from('wallet_transactions').select('*').eq('type', 'refund').order('created_at', { ascending: false }),
  ]);

  const tableMissing = Boolean(refRes.error && isMissingTableError(refRes.error));
  if (refRes.error && !tableMissing) throw refRes.error;
  if (ordRes.error) throw ordRes.error;

  const refundRows = tableMissing ? [] : refRes.data || [];
  const orders = ordRes.data || [];
  const itemsByOrder = new Map();
  (itemsRes.data || []).forEach((it) => {
    const k = String(it.order_id);
    if (!itemsByOrder.has(k)) itemsByOrder.set(k, []);
    itemsByOrder.get(k).push(it);
  });
  const userMap = new Map((usersRes.data || []).map((u) => [String(u.id), u]));
  const orderMap = new Map(orders.map((o) => [String(o.id), o]));
  const walletRefundTxs = wtxRes.data || [];

  const orderSummaries = orders.map((o) => {
    const oItems = itemsByOrder.get(String(o.id)) || [];
    const stats = computeOrderFinancialRefundStats({
      order: o,
      orderItems: oItems,
      allRefunds: refundRows,
      walletRefundTxs,
    });
    const u = userMap.get(String(o.user_id)) || {};
    return {
      id: o.id,
      order_number: o.order_number,
      user_id: o.user_id,
      customer_name: o.customer_name || u.full_name || 'Customer',
      customer_phone: o.customer_phone || u.mobile || o.user_id,
      payment_method: o.payment_method,
      payment_status: o.payment_status,
      order_status: o.order_status || o.status,
      created_at: o.created_at,
      ...stats,
    };
  });
  const summaryMap = new Map(orderSummaries.map((s) => [String(s.id), s]));

  const linkedTxIds = new Set(refundRows.map((r) => r.wallet_transaction_id).filter(Boolean));
  const walletRefunds = walletRefundTxs
    .filter((tx) => !linkedTxIds.has(tx.id))
    .map((tx) => {
      const u = userMap.get(String(tx.user_id)) || {};
      const ord = tx.order_id ? orderMap.get(String(tx.order_id)) : null;
      return {
        id: `WTX_${tx.id}`,
        source: 'wallet_transaction',
        order_id: tx.order_id || '—',
        order_number: ord?.order_number || tx.order_id || '—',
        user_id: tx.user_id,
        customer_name: u.full_name || 'Customer',
        customer_phone: u.mobile || tx.user_id,
        original_order_amount: ord
          ? computeOrderOriginalTotal(ord, itemsByOrder.get(String(ord.id)))
          : Number(tx.amount || 0),
        refund_amount: Number(tx.amount || 0),
        reason: tx.description || 'Historical Wallet Refund',
        status: tx.status || 'completed',
        mode: 'wallet',
        payment_method: ord?.payment_method || 'WALLET',
        transaction_reference: tx.id,
        created_at: tx.created_at,
      };
    });

  const refunds = refundRows.map((r) => {
    const ord = orderMap.get(String(r.order_id)) || {};
    const usr = userMap.get(String(r.user_id)) || {};
    const summary = summaryMap.get(String(r.order_id));
    return {
      ...r,
      source: 'refunds_table',
      order_number: ord.order_number || r.order_id,
      order_status: ord.order_status || ord.status,
      payment_status: ord.payment_status,
      payment_method: r.payment_method || ord.payment_method || '—',
      customer_name: r.customer_name || ord.customer_name || usr.full_name || 'Customer',
      customer_phone: r.customer_phone || ord.customer_phone || usr.mobile || r.user_id,
      order_eligible_remaining: summary ? summary.eligibleRefundable : 0,
    };
  });

  return { success: true, tableMissing, table: tableMissing ? 'refunds' : null, refunds, walletRefunds, orders: orderSummaries };
}

export async function createRefundRequest(payload) {
  try {
    return await callBackendJson('/api/admin/refunds', {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  } catch (err) {
    if (!shouldFallback(err)) throw err;
  }

  const orderId = String(payload.orderId || '').trim();
  const refundAmount = Number(payload.refundAmount);
  const reason = String(payload.reason || '').trim();
  const mode = String(payload.mode || 'wallet').toLowerCase();

  const [{ data: order }, { data: orderItems }, { data: existingRefunds, error: refErr }, { data: walletTxs }] =
    await Promise.all([
      supabase.from('orders').select('*').eq('id', orderId).maybeSingle(),
      supabase.from('order_items').select('*').eq('order_id', orderId),
      supabase.from('refunds').select('*').eq('order_id', orderId),
      supabase.from('wallet_transactions').select('*').eq('type', 'refund'),
    ]);

  if (refErr && isMissingTableError(refErr)) {
    throw new Error('Database table "refunds" is missing. Please run the schema SQL first.');
  }
  if (!order) throw new Error(`Order #${orderId} not found.`);

  const stats = computeOrderFinancialRefundStats({
    order,
    orderItems: orderItems || [],
    allRefunds: existingRefunds || [],
    walletRefundTxs: walletTxs || [],
  });
  if (!Number.isFinite(refundAmount) || refundAmount <= 0 || refundAmount > stats.eligibleRefundable + 0.001) {
    throw new Error(
      `Invalid refund amount ₹${refundAmount}. Maximum eligible remaining amount is ₹${stats.eligibleRefundable}.`
    );
  }

  const id = `REF_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
  const { data: created, error: insErr } = await supabase
    .from('refunds')
    .insert({
      id,
      order_id: order.id,
      return_id: payload.returnId || null,
      user_id: order.user_id,
      customer_name: order.customer_name || 'Customer',
      customer_phone: order.customer_phone || order.user_id,
      original_order_amount: stats.originalOrderTotal,
      refund_amount: Number(refundAmount.toFixed(2)),
      reason,
      status: payload.status === 'approved' ? 'approved' : 'pending',
      mode,
      payment_method: order.payment_method || 'ONLINE',
      transaction_reference: payload.transactionReference || null,
      admin_notes: payload.adminNotes || null,
    })
    .select()
    .maybeSingle();

  if (insErr) throw insErr;
  return { success: true, refund: created };
}

export function normalizeRefundTrackingStatus(row) {
  if (!row) return 'NONE';
  const raw = String(row.status || '').toLowerCase().trim();
  const gw = String(row.gateway_status || '').toUpperCase().trim();
  const notes = String(row.admin_notes || '').toUpperCase();
  if (raw === 'completed' || gw === 'SUCCESS') return 'REFUND_SUCCESS';
  if (raw === 'failed' || gw === 'FAILED' || gw === 'CANCELLED' || notes.includes('[REFUND_FAILED]')) {
    return 'REFUND_FAILED';
  }
  if (raw === 'processing' || gw === 'PENDING' || gw === 'ONHOLD') return 'REFUND_PROCESSING';
  if (raw === 'pending' || raw === 'approved') return 'REFUND_PENDING';
  if (raw === 'rejected') return 'REJECTED';
  return 'REFUND_PENDING';
}

export async function syncGatewayRefund(id) {
  return callBackendJson(`/api/admin/refunds/${encodeURIComponent(id)}/sync-gateway`, {
    method: 'POST',
  });
}

export async function updateRefundStatus(id, payload) {
  try {
    return await callBackendJson(`/api/admin/refunds/${encodeURIComponent(id)}`, {
      method: 'PATCH',
      body: JSON.stringify(payload),
    });
  } catch (err) {
    if (!shouldFallback(err)) throw err;
  }

  const nextStatus = String(payload.status || '').toLowerCase();
  const { data: refund, error: fetchErr } = await supabase.from('refunds').select('*').eq('id', id).maybeSingle();
  if (fetchErr) throw fetchErr;
  if (!refund) throw new Error('Refund record not found.');
  if (String(refund.status).toLowerCase() === 'completed') {
    throw new Error('Completed refunds cannot be modified or reprocessed.');
  }

  let walletTxId = refund.wallet_transaction_id || null;
  let finalRef = String(payload.transactionReference || refund.transaction_reference || '').trim() || null;
  let completedAt = null;

  if (nextStatus === 'completed') {
    const [{ data: order }, { data: orderItems }, { data: allRefunds }, { data: walletTxs }] = await Promise.all([
      supabase.from('orders').select('*').eq('id', refund.order_id).maybeSingle(),
      supabase.from('order_items').select('*').eq('order_id', refund.order_id),
      supabase.from('refunds').select('*').eq('order_id', refund.order_id),
      supabase.from('wallet_transactions').select('*').eq('type', 'refund'),
    ]);
    if (!order) throw new Error(`Order #${refund.order_id} not found.`);

    const otherRefunds = (allRefunds || []).filter((r) => String(r.id) !== String(refund.id));
    const stats = computeOrderFinancialRefundStats({
      order,
      orderItems: orderItems || [],
      allRefunds: otherRefunds,
      walletRefundTxs: walletTxs || [],
    });
    if (Number(refund.refund_amount) > stats.eligibleRefundable + 0.001) {
      throw new Error(`Refund ₹${refund.refund_amount} exceeds remaining eligible amount ₹${stats.eligibleRefundable}.`);
    }

    if (String(refund.mode).toLowerCase() === 'wallet') {
      const { data: usr } = await supabase
        .from('users')
        .select('id, wallet_balance')
        .eq('id', refund.user_id)
        .maybeSingle();
      if (!usr) throw new Error('Customer record not found for wallet credit.');
      const prevBal = Number(usr.wallet_balance || 0);
      const nextBal = Number((prevBal + Number(refund.refund_amount)).toFixed(2));
      const { error: wErr } = await supabase.from('users').update({ wallet_balance: nextBal }).eq('id', usr.id);
      if (wErr) throw wErr;

      const { data: txRow, error: txErr } = await supabase
        .from('wallet_transactions')
        .insert({
          user_id: usr.id,
          amount: Number(refund.refund_amount),
          type: 'refund',
          order_id: refund.order_id,
          description: `Refund [${refund.id}] for Order #${refund.order_id} - ${refund.reason}`,
          status: 'completed',
        })
        .select()
        .maybeSingle();
      if (txErr || !txRow) {
        await supabase.from('users').update({ wallet_balance: prevBal }).eq('id', usr.id);
        throw new Error(txErr?.message || 'Failed creating wallet transaction.');
      }
      walletTxId = txRow.id;
      finalRef = finalRef || txRow.id;
    } else if (String(refund.mode).toLowerCase() === 'gateway') {
      throw new Error(
        'Cashfree gateway refunds require live gateway verification. Use Sync Gateway Status instead of manually forcing completion.'
      );
    } else if (!finalRef) {
      throw new Error('A verified transaction/payment reference is required before marking a non-wallet refund completed.');
    }

    completedAt = new Date().toISOString();
    const newCompletedTotal = Number((stats.completedAmount + Number(refund.refund_amount)).toFixed(2));
    const nextPaymentStatus = newCompletedTotal >= stats.originalOrderTotal - 0.01 ? 'refunded' : 'partially_refunded';
    await supabase.from('orders').update({ payment_status: nextPaymentStatus }).eq('id', order.id);
  }

  const { data: updated, error: updErr } = await supabase
    .from('refunds')
    .update({
      status: nextStatus,
      transaction_reference: finalRef,
      wallet_transaction_id: walletTxId,
      admin_notes: payload.adminNotes || refund.admin_notes,
      completed_at: completedAt,
      updated_at: new Date().toISOString(),
    })
    .eq('id', id)
    .select()
    .maybeSingle();
  if (updErr) throw updErr;
  return { success: true, refund: updated };
}

// ---------------------------------------------------------------------------
// RETURNS API + SUPABASE RELATIONAL FALLBACK
// ---------------------------------------------------------------------------
export async function fetchReturnsData() {
  try {
    return await callBackendJson('/api/admin/returns');
  } catch (err) {
    if (!shouldFallback(err)) throw err;
  }

  const [retRes, ordRes, itemsRes, prodRes, usersRes, refRes, wtxRes] = await Promise.all([
    supabase.from('returns').select('*').order('created_at', { ascending: false }).limit(500),
    supabase.from('orders').select('*').order('created_at', { ascending: false }).limit(500),
    supabase.from('order_items').select('*'),
    supabase.from('products').select('id, name, image_url'),
    supabase.from('users').select('id, full_name, mobile'),
    supabase.from('refunds').select('*'),
    supabase.from('wallet_transactions').select('*').eq('type', 'refund'),
  ]);

  const tableMissing = Boolean(retRes.error && isMissingTableError(retRes.error));
  if (retRes.error && !tableMissing) throw retRes.error;
  if (ordRes.error) throw ordRes.error;

  const returnRows = tableMissing ? [] : retRes.data || [];
  const orders = ordRes.data || [];
  const orderItems = itemsRes.data || [];
  const prodMap = new Map((prodRes.data || []).map((p) => [String(p.id), p]));
  const userMap = new Map((usersRes.data || []).map((u) => [String(u.id), u]));
  const orderMap = new Map(orders.map((o) => [String(o.id), o]));
  const itemMap = new Map(orderItems.map((it) => [String(it.id), it]));

  const returnedByItem = new Map();
  returnRows
    .filter((r) => String(r.status).toLowerCase() !== 'rejected' && r.order_item_id)
    .forEach((r) => {
      const k = String(r.order_item_id);
      returnedByItem.set(k, (returnedByItem.get(k) || 0) + Number(r.returned_quantity || 0));
    });

  const itemsByOrder = new Map();
  orderItems.forEach((it) => {
    const k = String(it.order_id);
    const prod = prodMap.get(String(it.product_id || '')) || {};
    const purchasedQty = Number(it.quantity || 0);
    const alreadyReturned = returnedByItem.get(String(it.id)) || 0;
    if (!itemsByOrder.has(k)) itemsByOrder.set(k, []);
    itemsByOrder.get(k).push({
      ...it,
      product_image: prod.image_url || null,
      purchased_quantity: purchasedQty,
      already_returned_quantity: alreadyReturned,
      remaining_returnable_quantity: Math.max(0, purchasedQty - alreadyReturned),
    });
  });

  const refundRows = refRes.error ? [] : refRes.data || [];
  const walletRefundTxs = wtxRes.error ? [] : wtxRes.data || [];

  const returns = returnRows.map((r) => {
    const ord = orderMap.get(String(r.order_id)) || {};
    const it = itemMap.get(String(r.order_item_id || '')) || {};
    const prod = prodMap.get(String(r.product_id || it.product_id || '')) || {};
    const usr = userMap.get(String(r.user_id)) || {};
    return {
      ...r,
      order_number: ord.order_number || r.order_id,
      order_status: ord.order_status || ord.status,
      order_total: ord.total,
      product_name: r.product_name || it.product_name || prod.name || 'Product',
      product_image: r.product_image || prod.image_url || null,
      customer_name: r.customer_name || ord.customer_name || usr.full_name || 'Customer',
      customer_phone: r.customer_phone || ord.customer_phone || usr.mobile || r.user_id,
    };
  });

  const ordersWithItems = orders.map((o) => {
    const oItems = itemsByOrder.get(String(o.id)) || [];
    const u = userMap.get(String(o.user_id)) || {};
    const fin = computeOrderFinancialRefundStats({
      order: o,
      orderItems: oItems,
      allRefunds: refundRows,
      walletRefundTxs,
    });
    return {
      id: o.id,
      order_number: o.order_number,
      user_id: o.user_id,
      customer_name: o.customer_name || u.full_name || 'Customer',
      customer_phone: o.customer_phone || u.mobile || o.user_id,
      order_status: o.order_status || o.status,
      payment_method: o.payment_method,
      created_at: o.created_at,
      eligibleRefundable: fin.eligibleRefundable,
      items: oItems,
    };
  });

  return { success: true, tableMissing, table: tableMissing ? 'returns' : null, returns, orders: ordersWithItems };
}

export async function createReturnRequest(payload) {
  try {
    return await callBackendJson('/api/admin/returns', {
      method: 'POST',
      body: JSON.stringify(payload),
    });
  } catch (err) {
    if (!shouldFallback(err)) throw err;
  }

  const orderId = String(payload.orderId || '').trim();
  const orderItemId = String(payload.orderItemId || '').trim();
  const returnedQuantity = Math.floor(Number(payload.returnedQuantity));
  const reason = String(payload.reason || '').trim();

  const [{ data: order }, { data: item }, { data: existingReturns, error: retErr }] = await Promise.all([
    supabase.from('orders').select('*').eq('id', orderId).maybeSingle(),
    supabase.from('order_items').select('*').eq('id', orderItemId).eq('order_id', orderId).maybeSingle(),
    supabase.from('returns').select('*').eq('order_item_id', orderItemId),
  ]);
  if (retErr && isMissingTableError(retErr)) {
    throw new Error('Database table "returns" is missing. Please run the schema SQL first.');
  }
  if (!order || !item) throw new Error('Order item not found for this order.');

  const purchasedQuantity = Number(item.quantity || 0);
  const alreadyReturned = (existingReturns || [])
    .filter((r) => String(r.status).toLowerCase() !== 'rejected')
    .reduce((s, r) => s + Number(r.returned_quantity || 0), 0);
  const remainingQty = Math.max(0, purchasedQuantity - alreadyReturned);
  if (!Number.isFinite(returnedQuantity) || returnedQuantity <= 0 || returnedQuantity > remainingQty) {
    throw new Error(`Invalid return quantity. Remaining returnable quantity: ${remainingQty}`);
  }

  const { data: prod } = item.product_id
    ? await supabase.from('products').select('name, image_url').eq('id', item.product_id).maybeSingle()
    : { data: null };
  const returnId = `RET_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
  const unitPrice = Number(item.price || 0);
  const refundAmount = Number((unitPrice * returnedQuantity).toFixed(2));

  const { data: created, error: insErr } = await supabase
    .from('returns')
    .insert({
      id: returnId,
      order_id: order.id,
      order_item_id: item.id,
      product_id: item.product_id || null,
      variant_id: item.variant_id || null,
      user_id: order.user_id,
      customer_name: order.customer_name || 'Customer',
      customer_phone: order.customer_phone || order.user_id,
      product_name: item.product_name || prod?.name || 'Product',
      product_image: prod?.image_url || null,
      unit_price: unitPrice,
      purchased_quantity: purchasedQuantity,
      returned_quantity: returnedQuantity,
      refund_amount: refundAmount,
      reason,
      status: 'requested',
      restocked: false,
      admin_notes: payload.adminNotes || null,
    })
    .select()
    .maybeSingle();

  if (insErr) throw insErr;
  return { success: true, returnRecord: created };
}

export async function updateReturnStatus(id, payload) {
  try {
    return await callBackendJson(`/api/admin/returns/${encodeURIComponent(id)}`, {
      method: 'PATCH',
      body: JSON.stringify(payload),
    });
  } catch (err) {
    if (!shouldFallback(err)) throw err;
  }

  const nextStatus = String(payload.status || '').toLowerCase();
  const { data: ret, error: fetchErr } = await supabase.from('returns').select('*').eq('id', id).maybeSingle();
  if (fetchErr) throw fetchErr;
  if (!ret) throw new Error('Return request not found.');

  let restockedFlag = Boolean(ret.restocked);
  const shouldRestock = nextStatus === 'restocked' || Boolean(payload.restockInventory);
  if (shouldRestock && !restockedFlag && nextStatus !== 'rejected') {
    if (ret.variant_id) {
      const { data: variant } = await supabase
        .from('product_variants')
        .select('id, product_id, stock_total')
        .eq('id', ret.variant_id)
        .maybeSingle();
      if (variant) {
        const nextStock = Math.max(0, Number(variant.stock_total || 0) + Number(ret.returned_quantity || 0));
        await supabase.from('product_variants').update({ stock_total: nextStock }).eq('id', variant.id);
        if (variant.product_id && nextStock > 0) {
          await supabase.from('products').update({ status: 'active' }).eq('id', variant.product_id);
        }
      }
    }
    restockedFlag = true;
  }

  const { data: updated, error: updErr } = await supabase
    .from('returns')
    .update({
      status: nextStatus,
      restocked: restockedFlag,
      admin_notes: payload.adminNotes || ret.admin_notes,
      completed_at:
        nextStatus === 'completed' || nextStatus === 'restocked'
          ? ret.completed_at || new Date().toISOString()
          : ret.completed_at,
      updated_at: new Date().toISOString(),
    })
    .eq('id', id)
    .select()
    .maybeSingle();

  if (updErr) throw updErr;
  return { success: true, returnRecord: updated };
}
