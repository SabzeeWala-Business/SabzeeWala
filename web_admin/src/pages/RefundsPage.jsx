import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { PageHead, Stat, Modal, Empty } from '../components/ui';
import { money, statusPill } from '../utils/admin';
import {
  fetchRefundsData,
  createRefundRequest,
  updateRefundStatus,
  syncGatewayRefund,
  normalizeRefundTrackingStatus,
} from '../utils/commerceOps';

const PAGE_SIZE = 15;

function refundBadgeClass(status, row = null) {
  const track = row ? normalizeRefundTrackingStatus(row) : String(status || '').toUpperCase();
  if (track === 'REFUND_SUCCESS' || track === 'COMPLETED') return 'ok';
  if (track === 'REFUND_FAILED' || track === 'FAILED' || track === 'REJECTED') return 'danger';
  return 'warn';
}

export default function RefundsPage() {
  const [refunds, setRefunds] = useState([]);
  const [walletRefunds, setWalletRefunds] = useState([]);
  const [orders, setOrders] = useState([]);
  const [tableMissing, setTableMissing] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [ok, setOk] = useState('');

  // Tabs & filters
  const [activeTab, setActiveTab] = useState('requests'); // requests | wallet_ledger
  const [search, setSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState('all');
  const [modeFilter, setModeFilter] = useState('all');
  const [page, setPage] = useState(1);

  // Create Refund Modal
  const [createOpen, setCreateOpen] = useState(false);
  const [newForm, setNewForm] = useState({
    orderId: '',
    refundAmount: '',
    reason: '',
    mode: 'wallet',
    transactionReference: '',
    adminNotes: '',
  });
  const [submitting, setSubmitting] = useState(false);

  // Process / Complete Refund Modal
  const [inspectRefund, setInspectRefund] = useState(null);
  const [processRef, setProcessRef] = useState('');
  const [processNotes, setProcessNotes] = useState('');
  const [processing, setProcessing] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const res = await fetchRefundsData();
      setTableMissing(Boolean(res.tableMissing));
      setRefunds(res.refunds || []);
      setWalletRefunds(res.walletRefunds || []);
      setOrders(res.orders || []);
    } catch (err) {
      setError(err.message || 'Failed to load refunds.');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  const selectedOrderSummary = useMemo(
    () => orders.find((o) => String(o.id) === String(newForm.orderId)) || null,
    [orders, newForm.orderId]
  );

  const stats = useMemo(() => {
    const completedList = refunds.filter((r) => normalizeRefundTrackingStatus(r) === 'REFUND_SUCCESS');
    const pendingList = refunds.filter((r) =>
      ['REFUND_PENDING', 'REFUND_PROCESSING'].includes(normalizeRefundTrackingStatus(r))
    );
    const failedOrRejectedCount = refunds.filter((r) =>
      ['REFUND_FAILED', 'REJECTED'].includes(normalizeRefundTrackingStatus(r))
    ).length;
    const completedAmt =
      completedList.reduce((s, r) => s + Number(r.refund_amount || 0), 0) +
      walletRefunds.reduce((s, r) => s + Number(r.refund_amount || 0), 0);
    const pendingAmt = pendingList.reduce((s, r) => s + Number(r.refund_amount || 0), 0);
    return {
      totalCount: refunds.length + walletRefunds.length,
      completedAmt,
      pendingAmt,
      pendingCount: pendingList.length,
      rejectedCount: failedOrRejectedCount,
    };
  }, [refunds, walletRefunds]);

  const activeRows = activeTab === 'wallet_ledger' ? walletRefunds : refunds;

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    return activeRows.filter((r) => {
      if (statusFilter !== 'all' && String(r.status).toLowerCase() !== statusFilter) return false;
      if (modeFilter !== 'all' && String(r.mode).toLowerCase() !== modeFilter) return false;
      if (!q) return true;
      return (
        String(r.id || '').toLowerCase().includes(q) ||
        String(r.order_id || '').toLowerCase().includes(q) ||
        String(r.order_number || '').toLowerCase().includes(q) ||
        String(r.customer_name || '').toLowerCase().includes(q) ||
        String(r.customer_phone || '').toLowerCase().includes(q) ||
        String(r.transaction_reference || '').toLowerCase().includes(q) ||
        String(r.reason || '').toLowerCase().includes(q)
      );
    });
  }, [activeRows, search, statusFilter, modeFilter]);

  const totalPages = Math.max(1, Math.ceil(filtered.length / PAGE_SIZE));
  const paginated = useMemo(() => {
    const safePage = Math.min(page, totalPages);
    const start = (safePage - 1) * PAGE_SIZE;
    return filtered.slice(start, start + PAGE_SIZE);
  }, [filtered, page, totalPages]);

  useEffect(() => {
    setPage(1);
  }, [activeTab, search, statusFilter, modeFilter]);

  const handleCreate = async (e) => {
    e.preventDefault();
    if (!selectedOrderSummary) {
      setError('Please select a valid order.');
      return;
    }
    const amt = Number(newForm.refundAmount);
    if (!Number.isFinite(amt) || amt <= 0) {
      setError('Refund amount must be greater than ₹0.');
      return;
    }
    if (amt > selectedOrderSummary.eligibleRefundable + 0.001) {
      setError(
        `Refund amount (${money(amt)}) cannot exceed remaining eligible refundable amount (${money(
          selectedOrderSummary.eligibleRefundable
        )}).`
      );
      return;
    }
    if (!newForm.reason.trim()) {
      setError('Refund reason is required.');
      return;
    }

    setSubmitting(true);
    setError('');
    setOk('');
    try {
      await createRefundRequest({
        orderId: selectedOrderSummary.id,
        refundAmount: amt,
        reason: newForm.reason.trim(),
        mode: newForm.mode,
        transactionReference: newForm.transactionReference.trim(),
        adminNotes: newForm.adminNotes.trim(),
      });
      setOk(`Refund request created for Order #${selectedOrderSummary.id}.`);
      setCreateOpen(false);
      setNewForm({ orderId: '', refundAmount: '', reason: '', mode: 'wallet', transactionReference: '', adminNotes: '' });
      await load();
    } catch (err) {
      setError(err.message || 'Failed to create refund request.');
    } finally {
      setSubmitting(false);
    }
  };

  const handleGatewaySync = async (refund) => {
    setProcessing(true);
    setError('');
    setOk('');
    try {
      const res = await syncGatewayRefund(refund.id);
      const updated = res.refund;
      const track = normalizeRefundTrackingStatus(updated || refund);
      setOk(`Gateway status synced for ${refund.id}: ${track}`);
      setInspectRefund(null);
      await load();
    } catch (err) {
      setError(err.message || 'Failed to sync Cashfree gateway refund status.');
    } finally {
      setProcessing(false);
    }
  };

  const handleStatusChange = async (refund, nextStatus) => {
    if (nextStatus === 'completed') {
      if (String(refund.mode).toLowerCase() !== 'wallet' && !processRef.trim() && !refund.transaction_reference) {
        setError('Please enter a verified gateway / UPI / bank transaction reference before completing.');
        return;
      }
      const confirmMsg =
        String(refund.mode).toLowerCase() === 'wallet'
          ? `Credit ${money(refund.refund_amount)} to ${refund.customer_name}'s SabzeeWala Wallet and mark refund COMPLETED?`
          : `Confirm non-wallet refund of ${money(refund.refund_amount)} with reference "${
              processRef.trim() || refund.transaction_reference
            }" as COMPLETED?`;
      if (!window.confirm(confirmMsg)) return;
    }

    setProcessing(true);
    setError('');
    setOk('');
    try {
      await updateRefundStatus(refund.id, {
        status: nextStatus,
        transactionReference: processRef.trim() || refund.transaction_reference || '',
        adminNotes: processNotes.trim(),
      });
      setOk(
        nextStatus === 'completed'
          ? `Refund ${refund.id} completed and order payment status synchronized.`
          : `Refund ${refund.id} updated to "${nextStatus}".`
      );
      setInspectRefund(null);
      await load();
    } catch (err) {
      setError(err.message || 'Failed to update refund status.');
    } finally {
      setProcessing(false);
    }
  };

  return (
    <div>
      <PageHead
        title="Refunds Management"
        subtitle="Track refund requests, enforce order-level refundable limits, credit customer wallets, and audit completed payouts."
        actions={
          <div style={{ display: 'flex', gap: 8 }}>
            <button type="button" className="btn btn-secondary btn-sm" onClick={load}>
              Refresh
            </button>
            <button
              type="button"
              className="btn btn-primary btn-sm"
              disabled={tableMissing}
              onClick={() => {
                setError('');
                setCreateOpen(true);
              }}
            >
              + New Refund Request
            </button>
          </div>
        }
      />

      {tableMissing && (
        <div className="sz-alert warn" style={{ marginBottom: 16 }}>
          <strong>Database Setup Required:</strong> Table <code>public.refunds</code> has not been created in
          Supabase yet. Run the <code>refunds</code> table DDL from{' '}
          <code>web_admin/supabase_admin_extras.sql</code> in Supabase SQL Editor. Historical wallet refunds in{' '}
          <code>wallet_transactions</code> remain visible below.
        </div>
      )}

      {error && (
        <div className="sz-alert error" style={{ marginBottom: 14 }}>
          {error}
        </div>
      )}
      {ok && (
        <div className="sz-alert ok" style={{ marginBottom: 14 }}>
          {ok}
        </div>
      )}

      <div className="sz-stats" style={{ marginBottom: 18 }}>
        <Stat label="Total Refund Records" value={stats.totalCount} sub="Requests + wallet refunds" tone="blue" />
        <Stat label="Completed Refunds" value={money(stats.completedAmt)} sub="Confirmed disbursements" tone="green" />
        <Stat
          label="Pending / Processing"
          value={money(stats.pendingAmt)}
          sub={`${stats.pendingCount} active request(s)`}
          tone="amber"
        />
        <Stat label="Rejected Requests" value={stats.rejectedCount} sub="Cancelled / declined" tone="purple" />
      </div>

      {/* Tabs */}
      <div style={{ display: 'flex', gap: 8, borderBottom: '2px solid var(--border)', marginBottom: 16, paddingBottom: 8 }}>
        <button
          type="button"
          className={`btn ${activeTab === 'requests' ? 'btn-primary' : 'btn-ghost'}`}
          onClick={() => setActiveTab('requests')}
        >
          💸 Refund Requests ({refunds.length})
        </button>
        <button
          type="button"
          className={`btn ${activeTab === 'wallet_ledger' ? 'btn-primary' : 'btn-ghost'}`}
          onClick={() => setActiveTab('wallet_ledger')}
        >
          📒 Historical Wallet Refunds ({walletRefunds.length})
        </button>
      </div>

      {/* Filters */}
      <div
        className="sz-card"
        style={{
          padding: 14,
          marginBottom: 16,
          display: 'flex',
          flexWrap: 'wrap',
          gap: 10,
          alignItems: 'center',
        }}
      >
        <input
          type="text"
          placeholder="Search by Refund ID, Order ID, Customer, Mobile, Reason, or Reference..."
          value={search}
          onChange={(e) => setSearch(e.target.value)}
          style={{
            flex: 1,
            minWidth: 230,
            padding: '8px 12px',
            borderRadius: 8,
            border: '1px solid var(--border)',
            fontSize: 13,
          }}
        />
        <select
          value={statusFilter}
          onChange={(e) => setStatusFilter(e.target.value)}
          style={{ padding: '8px 10px', borderRadius: 8, border: '1px solid var(--border)', fontSize: 13 }}
        >
          <option value="all">All Statuses</option>
          <option value="pending">REFUND_PENDING</option>
          <option value="processing">REFUND_PROCESSING</option>
          <option value="completed">REFUND_SUCCESS</option>
          <option value="failed">REFUND_FAILED</option>
          <option value="rejected">REJECTED</option>
        </select>
        <select
          value={modeFilter}
          onChange={(e) => setModeFilter(e.target.value)}
          style={{ padding: '8px 10px', borderRadius: 8, border: '1px solid var(--border)', fontSize: 13 }}
        >
          <option value="all">All Modes</option>
          <option value="wallet">Wallet Credit</option>
          <option value="gateway">Cashfree / Gateway</option>
          <option value="upi">UPI</option>
          <option value="bank">Bank Transfer</option>
          <option value="manual">Manual</option>
        </select>
      </div>

      {/* Refunds Table */}
      <div className="sz-table-wrap">
        {loading ? (
          <div style={{ padding: 24 }}>Loading refund records...</div>
        ) : filtered.length === 0 ? (
          <Empty
            text={
              activeTab === 'wallet_ledger'
                ? 'No standalone historical wallet refund entries found.'
                : tableMissing
                  ? 'Waiting for public.refunds table creation in Supabase.'
                  : refunds.length === 0
                    ? 'No refund requests recorded yet.'
                    : 'No refunds match your current filters.'
            }
          />
        ) : (
          <table className="sz-table">
            <thead>
              <tr>
                <th>Refund ID</th>
                <th>Order</th>
                <th>Customer</th>
                <th>Original / Refund</th>
                <th>Mode & Method</th>
                <th>Reason & Ref</th>
                <th>Status</th>
                <th>Date</th>
                {activeTab === 'requests' && <th>Actions</th>}
              </tr>
            </thead>
            <tbody>
              {paginated.map((r) => (
                <tr key={r.id}>
                  <td style={{ fontWeight: 700, fontSize: 12 }}>{r.id}</td>
                  <td style={{ fontSize: 12 }}>
                    <div style={{ fontWeight: 700 }}>{r.order_number || r.order_id}</div>
                    {r.order_number && r.order_number !== r.order_id && (
                      <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>{r.order_id}</div>
                    )}
                  </td>
                  <td>
                    <div style={{ fontWeight: 600, fontSize: 13 }}>{r.customer_name}</div>
                    <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>{r.customer_phone}</div>
                  </td>
                  <td>
                    <div style={{ fontWeight: 800, color: '#059669' }}>{money(r.refund_amount)}</div>
                    <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                      of {money(r.original_order_amount)}
                    </div>
                  </td>
                  <td style={{ fontSize: 12 }}>
                    <div style={{ fontWeight: 600, textTransform: 'uppercase' }}>{r.mode}</div>
                    <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>Paid via {r.payment_method}</div>
                  </td>
                  <td style={{ maxWidth: 220, fontSize: 12 }}>
                    <div>{r.reason}</div>
                    {r.transaction_reference && (
                      <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                        Ref: {r.transaction_reference}
                      </div>
                    )}
                  </td>
                  <td>
                    <span className={`pill ${refundBadgeClass(r.status, r) || statusPill(r.status)}`}>
                      {r.tracking_status || normalizeRefundTrackingStatus(r)}
                    </span>
                  </td>
                  <td style={{ fontSize: 12, color: 'var(--text-muted)', whiteSpace: 'nowrap' }}>
                    {r.created_at ? new Date(r.created_at).toLocaleDateString('en-IN') : '—'}
                  </td>
                  {activeTab === 'requests' && (
                    <td>
                      <button
                        type="button"
                        className="btn btn-secondary btn-sm"
                        onClick={() => {
                          setInspectRefund(r);
                          setProcessRef(r.transaction_reference || '');
                          setProcessNotes(r.admin_notes || '');
                          setError('');
                        }}
                      >
                        {r.status === 'completed' || r.status === 'rejected' ? 'View' : 'Manage'}
                      </button>
                    </td>
                  )}
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>

      {/* Pagination */}
      {filtered.length > PAGE_SIZE && (
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 14 }}>
          <span style={{ fontSize: 12, color: 'var(--text-muted)' }}>
            Showing {(page - 1) * PAGE_SIZE + 1}–{Math.min(page * PAGE_SIZE, filtered.length)} of {filtered.length}
          </span>
          <div style={{ display: 'flex', gap: 8 }}>
            <button
              type="button"
              className="btn btn-secondary btn-sm"
              disabled={page <= 1}
              onClick={() => setPage((p) => p - 1)}
            >
              Previous
            </button>
            <button
              type="button"
              className="btn btn-secondary btn-sm"
              disabled={page >= totalPages}
              onClick={() => setPage((p) => p + 1)}
            >
              Next
            </button>
          </div>
        </div>
      )}

      {/* New Refund Request Modal */}
      {createOpen && (
        <Modal open title="Create Refund Request" onClose={() => setCreateOpen(false)} wide>
          <form className="sz-form" onSubmit={handleCreate}>
            <div>
              <label>Select Order *</label>
              <select
                required
                value={newForm.orderId}
                onChange={(e) => {
                  const ord = orders.find((o) => String(o.id) === e.target.value);
                  setNewForm((prev) => ({
                    ...prev,
                    orderId: e.target.value,
                    refundAmount: ord ? String(ord.eligibleRefundable) : '',
                  }));
                }}
              >
                <option value="">-- Choose an order --</option>
                {orders.map((o) => (
                  <option key={o.id} value={o.id} disabled={o.eligibleRefundable <= 0}>
                    {o.order_number || o.id} — {o.customer_name} ({money(o.originalOrderTotal)} • Eligible:{' '}
                    {money(o.eligibleRefundable)})
                  </option>
                ))}
              </select>
            </div>

            {selectedOrderSummary && (
              <div
                style={{
                  padding: 12,
                  borderRadius: 10,
                  background: '#f8fafc',
                  border: '1px solid var(--border)',
                  fontSize: 12,
                  display: 'grid',
                  gridTemplateColumns: 'repeat(auto-fit, minmax(140px, 1fr))',
                  gap: 8,
                }}
              >
                <div>
                  <strong>Order Total:</strong> {money(selectedOrderSummary.originalOrderTotal)}
                </div>
                <div>
                  <strong>Already Refunded:</strong> {money(selectedOrderSummary.completedAmount)}
                </div>
                <div>
                  <strong>Pending Refunds:</strong> {money(selectedOrderSummary.pendingOrProcessingAmount)}
                </div>
                <div style={{ color: '#059669', fontWeight: 700 }}>
                  <strong>Max Eligible:</strong> {money(selectedOrderSummary.eligibleRefundable)}
                </div>
              </div>
            )}

            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 12 }}>
              <div>
                <label>Refund Amount (₹) *</label>
                <input
                  type="number"
                  step="0.01"
                  min="1"
                  max={selectedOrderSummary ? selectedOrderSummary.eligibleRefundable : undefined}
                  required
                  value={newForm.refundAmount}
                  onChange={(e) => setNewForm({ ...newForm, refundAmount: e.target.value })}
                />
              </div>
              <div>
                <label>Refund Mode *</label>
                <select
                  value={newForm.mode}
                  onChange={(e) => setNewForm({ ...newForm, mode: e.target.value })}
                >
                  <option value="wallet">SabzeeWala Wallet (Instant Auto-Credit on Complete)</option>
                  <option value="gateway">Cashfree / Original Payment Source</option>
                  <option value="upi">Manual UPI Payout</option>
                  <option value="bank">Bank Transfer (NEFT/IMPS)</option>
                  <option value="manual">Manual Adjustment</option>
                </select>
              </div>
            </div>

            <div>
              <label>Refund Reason *</label>
              <textarea
                rows={2}
                required
                placeholder="e.g. Damaged produce, missing item, cancelled prepaid order..."
                value={newForm.reason}
                onChange={(e) => setNewForm({ ...newForm, reason: e.target.value })}
              />
            </div>

            <div>
              <label>Admin Notes (Optional)</label>
              <input
                type="text"
                value={newForm.adminNotes}
                onChange={(e) => setNewForm({ ...newForm, adminNotes: e.target.value })}
              />
            </div>

            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 8 }}>
              <button type="button" className="btn btn-secondary" onClick={() => setCreateOpen(false)}>
                Cancel
              </button>
              <button type="submit" className="btn btn-primary" disabled={submitting}>
                {submitting ? 'Creating...' : 'Create Pending Refund'}
              </button>
            </div>
          </form>
        </Modal>
      )}

      {/* Manage / Approve / Complete Refund Modal */}
      {inspectRefund && (
        <Modal open title={`Refund ${inspectRefund.id}`} onClose={() => setInspectRefund(null)} wide>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            <div
              style={{
                padding: 12,
                borderRadius: 10,
                background: '#f8fafc',
                border: '1px solid var(--border)',
                fontSize: 13,
                display: 'grid',
                gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))',
                gap: 8,
              }}
            >
              <div>
                <strong>Order:</strong> {inspectRefund.order_number || inspectRefund.order_id}
              </div>
              <div>
                <strong>Customer:</strong> {inspectRefund.customer_name} ({inspectRefund.customer_phone})
              </div>
              <div>
                <strong>Original Order:</strong> {money(inspectRefund.original_order_amount)}
              </div>
              <div>
                <strong>Refund Amount:</strong>{' '}
                <span style={{ color: '#059669', fontWeight: 800 }}>{money(inspectRefund.refund_amount)}</span>
              </div>
              <div>
                <strong>Mode:</strong> {inspectRefund.mode}
              </div>
              <div>
                <strong>Payment Method:</strong> {inspectRefund.payment_method}
              </div>
              <div>
                <strong>Status:</strong> {inspectRefund.status}
              </div>
              {inspectRefund.completed_at && (
                <div>
                  <strong>Completed At:</strong> {new Date(inspectRefund.completed_at).toLocaleString('en-IN')}
                </div>
              )}
            </div>

            <div style={{ fontSize: 13 }}>
              <strong>Reason:</strong> {inspectRefund.reason}
            </div>

            {(inspectRefund.status !== 'completed' &&
              (inspectRefund.status !== 'rejected' ||
                normalizeRefundTrackingStatus(inspectRefund) === 'REFUND_FAILED')) ? (
              <>
                <div className="sz-field">
                  <label>
                    {inspectRefund.mode === 'wallet'
                      ? 'Transaction Reference (Auto-generated from Wallet ledger if left blank)'
                      : 'Verified Gateway / UTR / Bank Reference (Required to mark Completed)'}
                  </label>
                  <input
                    type="text"
                    placeholder="e.g. UTR123456789 or CF_REF_9981"
                    value={processRef}
                    onChange={(e) => setProcessRef(e.target.value)}
                  />
                </div>
                <div className="sz-field">
                  <label>Admin Notes</label>
                  <textarea
                    rows={2}
                    value={processNotes}
                    onChange={(e) => setProcessNotes(e.target.value)}
                  />
                </div>
                <div style={{ display: 'flex', flexWrap: 'wrap', justifyContent: 'flex-end', gap: 8, marginTop: 6 }}>
                  <button
                    type="button"
                    className="btn btn-danger"
                    disabled={processing}
                    onClick={() => handleStatusChange(inspectRefund, 'rejected')}
                  >
                    Reject
                  </button>
                  {inspectRefund.status === 'pending' && (
                    <button
                      type="button"
                      className="btn btn-secondary"
                      disabled={processing}
                      onClick={() => handleStatusChange(inspectRefund, 'approved')}
                    >
                      Approve
                    </button>
                  )}
                  {(inspectRefund.status === 'pending' || inspectRefund.status === 'approved') && (
                    <button
                      type="button"
                      className="btn btn-secondary"
                      disabled={processing}
                      onClick={() => handleStatusChange(inspectRefund, 'processing')}
                    >
                      Mark Processing
                    </button>
                  )}
                  {inspectRefund.mode === 'gateway' ? (
                    <button
                      type="button"
                      className="btn btn-primary"
                      disabled={processing}
                      onClick={() => handleGatewaySync(inspectRefund)}
                    >
                      {processing
                        ? 'Checking Cashfree...'
                        : normalizeRefundTrackingStatus(inspectRefund) === 'REFUND_PROCESSING'
                          ? 'Sync Cashfree Gateway Status'
                          : 'Initiate / Sync Cashfree Refund'}
                    </button>
                  ) : (
                    <button
                      type="button"
                      className="btn btn-primary"
                      disabled={processing}
                      onClick={() => handleStatusChange(inspectRefund, 'completed')}
                    >
                      {processing
                        ? 'Processing...'
                        : inspectRefund.mode === 'wallet'
                          ? 'Credit Wallet & Complete Refund'
                          : 'Confirm Reference & Complete'}
                    </button>
                  )}
                </div>
              </>
            ) : (
              <div className="sz-alert info">
                This refund is finalized (<strong>{inspectRefund.status}</strong>).
                {inspectRefund.transaction_reference && (
                  <> Transaction Ref: <code>{inspectRefund.transaction_reference}</code>.</>
                )}
              </div>
            )}
          </div>
        </Modal>
      )}
    </div>
  );
}
