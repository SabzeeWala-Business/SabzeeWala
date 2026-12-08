/**
 * useNotifications — real-time + last-7-days store activity feed
 *
 * Loads store activity from the last 7 days (orders, wallet transactions,
 * customer signups, support tickets, push campaigns, inventory & purchase orders)
 * and subscribes to Supabase Realtime for instant live updates.
 */
import { useCallback, useEffect, useRef, useState } from 'react';
import { supabase } from '../supabase';

const MAX_NOTIFS = 200;
const SEVEN_DAYS_MS = 7 * 24 * 60 * 60 * 1000;
const RECENT_UNREAD_MS = 2 * 60 * 60 * 1000;

const STATUS_LABEL = {
  placed:           { label: 'Order Placed',       icon: '🛍️', color: '#2563eb' },
  pending:          { label: 'Order Pending',       icon: '⏳', color: '#2563eb' },
  confirmed:        { label: 'Order Confirmed',     icon: '✅', color: '#0c831f' },
  packing:          { label: 'Being Packed',        icon: '📦', color: '#ca8a04' },
  packed:           { label: 'Packed & Ready',      icon: '📦', color: '#ca8a04' },
  shipped:          { label: 'Shipped / Picked Up', icon: '🛵', color: '#7c3aed' },
  out_for_delivery: { label: 'Out for Delivery',    icon: '🚀', color: '#7c3aed' },
  delivered:        { label: 'Delivered',           icon: '🎉', color: '#0c831f' },
  cancelled:        { label: 'Cancelled',           icon: '❌', color: '#dc2626' },
  failed:           { label: 'Payment Failed',      icon: '💳', color: '#dc2626' },
};

function getStatusMeta(status) {
  const key = String(status || '').toLowerCase().replace(/[\s-]/g, '_');
  return STATUS_LABEL[key] || { label: status || 'Updated', icon: '📋', color: '#475569' };
}

function makeId(prefix = 'act') {
  return `${prefix}-${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
}

function formatOrderRef(payload) {
  const id = payload?.order_number || payload?.id || '';
  return id ? `#${String(id).slice(-6)}` : '';
}

function formatAmount(value) {
  const n = Number(value);
  return Number.isFinite(n) && n > 0 ? `₹${Math.round(n)}` : '';
}

function getCustomer(payload) {
  return (
    payload?.customer_name ||
    payload?.delivery_name ||
    payload?.user_name ||
    payload?.full_name ||
    payload?.mobile ||
    ''
  );
}

function isRecent(iso) {
  if (!iso) return false;
  return Date.now() - new Date(iso).getTime() <= RECENT_UNREAD_MS;
}

function withinLast7Days(iso) {
  if (!iso) return false;
  const ts = new Date(iso).getTime();
  return Number.isFinite(ts) && Date.now() - ts <= SEVEN_DAYS_MS;
}

function sortAndTrim(list) {
  return [...list]
    .filter((n) => withinLast7Days(n.timestamp))
    .sort((a, b) => new Date(b.timestamp).getTime() - new Date(a.timestamp).getTime())
    .slice(0, MAX_NOTIFS);
}

export function useNotifications() {
  const [notifications, setNotifications] = useState([]);
  const [loading, setLoading] = useState(true);
  const addedIds = useRef(new Set());

  const addNotif = useCallback((notif) => {
    const key = notif.eventKey;
    if (key && addedIds.current.has(key)) return;
    if (key) addedIds.current.add(key);

    setNotifications((prev) => sortAndTrim([notif, ...prev]));
  }, []);

  const loadLast7Days = useCallback(async () => {
    setLoading(true);
    const sinceIso = new Date(Date.now() - SEVEN_DAYS_MS).toISOString();

    const safeRows = (result) => {
      if (result?.status !== 'fulfilled') return [];
      const res = result.value;
      if (!res || res.error || !Array.isArray(res.data)) return [];
      return res.data;
    };

    const [
      ordersRes,
      walletRes,
      usersRes,
      supportRes,
      pushRes,
      wastageRes,
      poRes,
    ] = await Promise.allSettled([
      supabase.from('orders').select('*').gte('created_at', sinceIso).order('created_at', { ascending: false }).limit(80),
      supabase.from('wallet_transactions').select('*').gte('created_at', sinceIso).order('created_at', { ascending: false }).limit(40),
      supabase.from('users').select('*').gte('created_at', sinceIso).order('created_at', { ascending: false }).limit(40),
      supabase.from('support_tickets').select('*').gte('created_at', sinceIso).order('created_at', { ascending: false }).limit(30),
      supabase.from('notifications').select('*').gte('created_at', sinceIso).order('created_at', { ascending: false }).limit(30),
      supabase.from('inventory_wastage').select('*').gte('created_at', sinceIso).order('created_at', { ascending: false }).limit(25),
      supabase.from('purchase_orders').select('*').gte('created_at', sinceIso).order('created_at', { ascending: false }).limit(25),
    ]);

    const feed = [];
    const seen = new Set();

    const pushItem = (item) => {
      if (!item.timestamp || !withinLast7Days(item.timestamp)) return;
      if (item.eventKey && seen.has(item.eventKey)) return;
      if (item.eventKey) seen.add(item.eventKey);
      feed.push(item);
    };

    // 1. Orders (placements + current status)
    safeRows(ordersRes).forEach((o) => {
      const ref = formatOrderRef(o);
      const amt = formatAmount(o.total);
      const st = String(o.order_status || 'placed').toLowerCase();
      const meta = getStatusMeta(st);
      const customer = getCustomer(o);
      const method = o.payment_method ? String(o.payment_method).toUpperCase() : '';
      const ts = o.updated_at || o.created_at;

      pushItem({
        id: `hist-order-${o.id}`,
        eventKey: `order-${o.id}-${st}`,
        category: 'orders',
        tag: 'Order',
        icon: st === 'placed' ? '🛍️' : meta.icon,
        accentColor: st === 'placed' ? '#0c831f' : meta.color,
        title: st === 'placed' ? `New Order ${ref}` : `${meta.label} ${ref}`,
        body: [customer || o.delivery_address, amt, method].filter(Boolean).join(' · ') || `Status: ${st.toUpperCase()}`,
        timestamp: ts,
        read: !isRecent(ts),
      });
    });

    // 2. Wallet transactions
    safeRows(walletRes).forEach((w) => {
      const isCredit = String(w.type || '').toLowerCase().includes('credit') || Number(w.amount) > 0;
      const amt = formatAmount(Math.abs(Number(w.amount || 0)));
      pushItem({
        id: `hist-wallet-${w.id}`,
        eventKey: `wallet-${w.id}`,
        category: 'wallet',
        tag: 'Wallet',
        icon: isCredit ? '💰' : '💸',
        accentColor: isCredit ? '#0c831f' : '#ea580c',
        title: `${isCredit ? 'Wallet Credit' : 'Wallet Debit'}${amt ? ` ${amt}` : ''}`,
        body: w.description || w.reason || w.type || 'Customer wallet transaction',
        timestamp: w.created_at,
        read: !isRecent(w.created_at),
      });
    });

    // 3. New customers
    safeRows(usersRes).forEach((u) => {
      const name = u.full_name || u.mobile || 'New Customer';
      pushItem({
        id: `hist-user-${u.id}`,
        eventKey: `user-${u.id}`,
        category: 'customers',
        tag: 'Customer',
        icon: '👤',
        accentColor: '#0284c7',
        title: `New Customer: ${name}`,
        body: [u.mobile ? `+91 ${String(u.mobile).slice(-10)}` : null, u.email].filter(Boolean).join(' · ') || 'Joined SabzeeWala',
        timestamp: u.created_at,
        read: !isRecent(u.created_at),
      });
    });

    // 4. Support tickets
    safeRows(supportRes).forEach((t) => {
      pushItem({
        id: `hist-support-${t.id}`,
        eventKey: `support-${t.id}`,
        category: 'support',
        tag: 'Support',
        icon: '💬',
        accentColor: '#9333ea',
        title: t.subject || 'Support Ticket',
        body: [t.customer_name || t.user_name, t.message || t.status].filter(Boolean).join(' · '),
        timestamp: t.created_at,
        read: !isRecent(t.created_at),
      });
    });

    // 5. Push notifications sent
    safeRows(pushRes).forEach((n) => {
      pushItem({
        id: `hist-push-${n.id}`,
        eventKey: `push-${n.id}`,
        category: 'alerts',
        tag: 'Push',
        icon: '📣',
        accentColor: '#ca8a04',
        title: n.title || 'Push Notification Sent',
        body: n.body || n.type || 'Notification dispatched',
        timestamp: n.created_at,
        read: !isRecent(n.created_at),
      });
    });

    // 6. Inventory wastage & purchase orders
    safeRows(wastageRes).forEach((w) => {
      pushItem({
        id: `hist-waste-${w.id}`,
        eventKey: `waste-${w.id}`,
        category: 'alerts',
        tag: 'Stock',
        icon: '⚠️',
        accentColor: '#dc2626',
        title: `Wastage: ${w.product_name || 'Inventory Item'}`,
        body: [w.quantity ? `${w.quantity} ${w.unit || ''}`.trim() : null, w.reason].filter(Boolean).join(' · ') || 'Stock adjustment logged',
        timestamp: w.created_at,
        read: !isRecent(w.created_at),
      });
    });

    safeRows(poRes).forEach((po) => {
      const amt = formatAmount(po.total_amount);
      pushItem({
        id: `hist-po-${po.id}`,
        eventKey: `po-${po.id}`,
        category: 'orders',
        tag: 'Supply',
        icon: '🧾',
        accentColor: '#0d9488',
        title: `Purchase Order ${po.po_number || ''}`.trim(),
        body: [po.supplier_name, amt, po.status].filter(Boolean).join(' · ') || 'Supplier restock order',
        timestamp: po.created_at,
        read: !isRecent(po.created_at),
      });
    });

    addedIds.current = seen;
    setNotifications(sortAndTrim(feed));
    setLoading(false);
  }, []);

  useEffect(() => {
    loadLast7Days();

    const ch = supabase
      .channel('admin-notifications-v2')
      .on(
        'postgres_changes',
        { event: 'INSERT', schema: 'public', table: 'orders' },
        (payload) => {
          const p = payload.new || {};
          const ref = formatOrderRef(p);
          const amt = formatAmount(p.total);
          const customer = getCustomer(p);
          addNotif({
            id: makeId('ord'),
            eventKey: `order-${p.id}-${String(p.order_status || 'placed').toLowerCase()}`,
            category: 'orders',
            tag: 'Order',
            icon: '🛍️',
            accentColor: '#0c831f',
            title: `New Order ${ref}`,
            body: [customer || p.delivery_address, p.order_status?.toUpperCase() || 'PLACED', amt].filter(Boolean).join(' · '),
            timestamp: p.created_at || new Date().toISOString(),
            read: false,
          });
        }
      )
      .on(
        'postgres_changes',
        { event: 'UPDATE', schema: 'public', table: 'orders' },
        (payload) => {
          const p = payload.new || {};
          const old = payload.old || {};
          if (p.order_status === old.order_status) return;
          const ref = formatOrderRef(p);
          const meta = getStatusMeta(p.order_status);
          const customer = getCustomer(p);
          addNotif({
            id: makeId('ord-upd'),
            eventKey: `order-${p.id}-${String(p.order_status || '').toLowerCase()}`,
            category: 'orders',
            tag: 'Order',
            icon: meta.icon,
            accentColor: meta.color,
            title: `${meta.label} ${ref}`,
            body: `${customer ? customer + ' · ' : ''}Status → ${p.order_status?.toUpperCase()}`,
            timestamp: new Date().toISOString(),
            read: false,
          });
        }
      )
      .on(
        'postgres_changes',
        { event: 'INSERT', schema: 'public', table: 'wallet_transactions' },
        (payload) => {
          const w = payload.new || {};
          const isCredit = String(w.type || '').toLowerCase().includes('credit') || Number(w.amount) > 0;
          const amt = formatAmount(Math.abs(Number(w.amount || 0)));
          addNotif({
            id: makeId('wal'),
            eventKey: `wallet-${w.id}`,
            category: 'wallet',
            tag: 'Wallet',
            icon: isCredit ? '💰' : '💸',
            accentColor: isCredit ? '#0c831f' : '#ea580c',
            title: `${isCredit ? 'Wallet Credit' : 'Wallet Debit'}${amt ? ` ${amt}` : ''}`,
            body: w.description || w.reason || 'Customer wallet transaction',
            timestamp: w.created_at || new Date().toISOString(),
            read: false,
          });
        }
      )
      .on(
        'postgres_changes',
        { event: 'INSERT', schema: 'public', table: 'support_tickets' },
        (payload) => {
          const t = payload.new || {};
          addNotif({
            id: makeId('sup'),
            eventKey: `support-${t.id}`,
            category: 'support',
            tag: 'Support',
            icon: '💬',
            accentColor: '#9333ea',
            title: t.subject || 'New Support Ticket',
            body: [t.customer_name || t.user_name, t.message].filter(Boolean).join(' · ') || 'Customer requested help',
            timestamp: t.created_at || new Date().toISOString(),
            read: false,
          });
        }
      )
      .subscribe();

    return () => {
      supabase.removeChannel(ch);
    };
  }, [addNotif, loadLast7Days]);

  const unreadCount = notifications.filter((n) => !n.read).length;

  const markAsRead = (id) =>
    setNotifications((prev) =>
      prev.map((n) => (n.id === id ? { ...n, read: true } : n))
    );

  const markAllRead = () =>
    setNotifications((prev) => prev.map((n) => ({ ...n, read: true })));

  const clearAll = () => {
    setNotifications([]);
    addedIds.current.clear();
  };

  return {
    notifications,
    unreadCount,
    loading,
    refresh: loadLast7Days,
    markAsRead,
    markAllRead,
    clearAll,
  };
}
