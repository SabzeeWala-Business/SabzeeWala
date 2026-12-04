import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { PageHead, Stat, Modal, Empty } from '../components/ui';
import { money, statusPill } from '../utils/admin';
import {
  fetchReturnsData,
  createReturnRequest,
  updateReturnStatus,
} from '../utils/commerceOps';

const PAGE_SIZE = 15;

const RETURN_STATUS_OPTIONS = [
  { id: 'requested', label: 'Requested' },
  { id: 'approved', label: 'Approved' },
  { id: 'pickup_scheduled', label: 'Pickup Scheduled' },
  { id: 'picked_up', label: 'Picked Up' },
  { id: 'completed', label: 'Completed' },
  { id: 'restocked', label: 'Restocked' },
  { id: 'rejected', label: 'Rejected' },
];

export default function ReturnsPage() {
  const [returnsList, setReturnsList] = useState([]);
  const [orders, setOrders] = useState([]);
  const [tableMissing, setTableMissing] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [ok, setOk] = useState('');

  // Filters & pagination
  const [search, setSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState('all');
  const [page, setPage] = useState(1);

  // Create Return Modal
  const [createOpen, setCreateOpen] = useState(false);
  const [newForm, setNewForm] = useState({
    orderId: '',
    orderItemId: '',
    returnedQuantity: 1,
    reason: '',
    createRefund: true,
    adminNotes: '',
  });
  const [submitting, setSubmitting] = useState(false);

  // Manage Return Modal
  const [inspectReturn, setInspectReturn] = useState(null);
  const [nextStatus, setNextStatus] = useState('approved');
  const [restockInventory, setRestockInventory] = useState(false);
  const [adminNotes, setAdminNotes] = useState('');
  const [saving, setSaving] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const res = await fetchReturnsData();
      setTableMissing(Boolean(res.tableMissing));
      setReturnsList(res.returns || []);
      setOrders(res.orders || []);
    } catch (err) {
      setError(err.message || 'Failed to load returns.');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  const selectedOrder = useMemo(
    () => orders.find((o) => String(o.id) === String(newForm.orderId)) || null,
    [orders, newForm.orderId]
  );

  const selectedOrderItem = useMemo(
    () =>
      selectedOrder?.items?.find((it) => String(it.id) === String(newForm.orderItemId)) || null,
    [selectedOrder, newForm.orderItemId]
  );

  const stats = useMemo(() => {
    const total = returnsList.length;
    const pending = returnsList.filter((r) =>
      ['requested', 'approved', 'pickup_scheduled', 'picked_up'].includes(String(r.status).toLowerCase())
    ).length;
    const completed = returnsList.filter((r) =>
      ['completed', 'restocked'].includes(String(r.status).toLowerCase())
    ).length;
    const unitsReturned = returnsList
      .filter((r) => String(r.status).toLowerCase() !== 'rejected')
      .reduce((s, r) => s + Number(r.returned_quantity || 0), 0);
    return { total, pending, completed, unitsReturned };
  }, [returnsList]);

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    return returnsList.filter((r) => {
      if (statusFilter !== 'all' && String(r.status).toLowerCase() !== statusFilter) return false;
      if (!q) return true;
      return (
        String(r.id || '').toLowerCase().includes(q) ||
        String(r.order_id || '').toLowerCase().includes(q) ||
        String(r.order_number || '').toLowerCase().includes(q) ||
        String(r.product_name || '').toLowerCase().includes(q) ||
        String(r.customer_name || '').toLowerCase().includes(q) ||
        String(r.customer_phone || '').toLowerCase().includes(q) ||
        String(r.reason || '').toLowerCase().includes(q)
      );
    });
  }, [returnsList, search, statusFilter]);

  const totalPages = Math.max(1, Math.ceil(filtered.length / PAGE_SIZE));
  const paginated = useMemo(() => {
    const safePage = Math.min(page, totalPages);
    const start = (safePage - 1) * PAGE_SIZE;
    return filtered.slice(start, start + PAGE_SIZE);
  }, [filtered, page, totalPages]);

  useEffect(() => {
    setPage(1);
  }, [search, statusFilter]);

  const handleCreate = async (e) => {
    e.preventDefault();
    if (!selectedOrder || !selectedOrderItem) {
      setError('Please select an order and purchased item.');
      return;
    }
    const qty = Math.floor(Number(newForm.returnedQuantity));
    if (!Number.isFinite(qty) || qty <= 0 || qty > selectedOrderItem.remaining_returnable_quantity) {
      setError(
        `Returned quantity must be between 1 and ${selectedOrderItem.remaining_returnable_quantity} unit(s).`
      );
      return;
    }
    if (!newForm.reason.trim()) {
      setError('Return reason is required.');
      return;
    }

    setSubmitting(true);
    setError('');
    setOk('');
    try {
      const res = await createReturnRequest({
        orderId: selectedOrder.id,
        orderItemId: selectedOrderItem.id,
        returnedQuantity: qty,
        reason: newForm.reason.trim(),
        createRefund: newForm.createRefund,
        adminNotes: newForm.adminNotes.trim(),
      });
      setOk(
        res.linkedRefundId
          ? `Return logged and linked Refund Request ${res.linkedRefundId} created.`
          : `Return request logged for Order #${selectedOrder.id}.`
      );
      setCreateOpen(false);
      setNewForm({ orderId: '', orderItemId: '', returnedQuantity: 1, reason: '', createRefund: true, adminNotes: '' });
      await load();
    } catch (err) {
      setError(err.message || 'Failed to log return request.');
    } finally {
      setSubmitting(false);
    }
  };

  const handleUpdate = async (e) => {
    e.preventDefault();
    if (!inspectReturn) return;
    setSaving(true);
    setError('');
    setOk('');
    try {
      await updateReturnStatus(inspectReturn.id, {
        status: nextStatus,
        restockInventory: nextStatus === 'restocked' || restockInventory,
        adminNotes: adminNotes.trim(),
      });
      setOk(`Return ${inspectReturn.id} updated to "${nextStatus}".`);
      setInspectReturn(null);
      await load();
    } catch (err) {
      setError(err.message || 'Failed to update return request.');
    } finally {
      setSaving(false);
    }
  };

  return (
    <div>
      <PageHead
        title="Returns Management"
        subtitle="Manage item-level returns, enforce purchased quantity limits, restock inventory safely, and sync orders."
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
              + Log Return Request
            </button>
          </div>
        }
      />

      {tableMissing && (
        <div className="sz-alert warn" style={{ marginBottom: 16 }}>
          <strong>Database Setup Required:</strong> Table <code>public.returns</code> has not been created in
          Supabase yet. Run the <code>returns</code> table DDL from{' '}
          <code>web_admin/supabase_admin_extras.sql</code> in Supabase SQL Editor, then click Refresh.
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
        <Stat label="Total Returns" value={stats.total} sub="All return requests" tone="blue" />
        <Stat label="Pending / Active" value={stats.pending} sub="Awaiting pickup or inspection" tone="amber" />
        <Stat label="Completed / Restocked" value={stats.completed} sub="Finalized returns" tone="green" />
        <Stat label="Units Returned" value={stats.unitsReturned} sub="Across non-rejected requests" tone="purple" />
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
          placeholder="Search by Return ID, Order ID, Product, Customer, Phone, or Reason..."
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
          {RETURN_STATUS_OPTIONS.map((opt) => (
            <option key={opt.id} value={opt.id}>
              {opt.label}
            </option>
          ))}
        </select>
      </div>

      {/* Returns Table */}
      <div className="sz-table-wrap">
        {loading ? (
          <div style={{ padding: 24 }}>Loading return requests...</div>
        ) : filtered.length === 0 ? (
          <Empty
            text={
              tableMissing
                ? 'Waiting for public.returns table creation in Supabase.'
                : returnsList.length === 0
                  ? 'No product return requests recorded yet.'
                  : 'No returns match your current filters.'
            }
          />
        ) : (
          <table className="sz-table">
            <thead>
              <tr>
                <th>Return ID</th>
                <th>Order</th>
                <th>Customer</th>
                <th>Product</th>
                <th>Qty / Value</th>
                <th>Reason</th>
                <th>Status</th>
                <th>Request Date</th>
                <th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {paginated.map((r) => (
                <tr key={r.id}>
                  <td style={{ fontWeight: 700, fontSize: 12 }}>{r.id}</td>
                  <td style={{ fontSize: 12 }}>
                    <div style={{ fontWeight: 700 }}>{r.order_number || r.order_id}</div>
                    {r.refund_id && (
                      <div style={{ fontSize: 11, color: '#059669' }}>Refund: {r.refund_id}</div>
                    )}
                  </td>
                  <td>
                    <div style={{ fontWeight: 600, fontSize: 13 }}>{r.customer_name}</div>
                    <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>{r.customer_phone}</div>
                  </td>
                  <td>
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                      {r.product_image ? (
                        <img
                          src={r.product_image}
                          alt={r.product_name}
                          style={{
                            width: 36,
                            height: 36,
                            objectFit: 'cover',
                            borderRadius: 8,
                            border: '1px solid var(--border)',
                          }}
                        />
                      ) : (
                        <div
                          style={{
                            width: 36,
                            height: 36,
                            borderRadius: 8,
                            background: '#f1f5f9',
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                          }}
                        >
                          📦
                        </div>
                      )}
                      <div>
                        <div style={{ fontWeight: 700, fontSize: 13 }}>{r.product_name}</div>
                        <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                          Unit: {money(r.unit_price)}
                        </div>
                      </div>
                    </div>
                  </td>
                  <td style={{ fontSize: 12 }}>
                    <div>
                      <strong>{r.returned_quantity}</strong> / {r.purchased_quantity} unit(s)
                    </div>
                    <div style={{ fontWeight: 700, color: '#059669' }}>{money(r.refund_amount)}</div>
                  </td>
                  <td style={{ maxWidth: 210, fontSize: 12 }}>{r.reason}</td>
                  <td>
                    <span className={`pill ${statusPill(r.status)}`}>{r.status}</span>
                    {r.restocked && (
                      <div style={{ fontSize: 10, color: '#059669', fontWeight: 700, marginTop: 2 }}>
                        Stock Restored
                      </div>
                    )}
                  </td>
                  <td style={{ fontSize: 12, color: 'var(--text-muted)', whiteSpace: 'nowrap' }}>
                    {r.created_at ? new Date(r.created_at).toLocaleDateString('en-IN') : '—'}
                  </td>
                  <td>
                    <button
                      type="button"
                      className="btn btn-secondary btn-sm"
                      onClick={() => {
                        setInspectReturn(r);
                        setNextStatus(r.status || 'approved');
                        setRestockInventory(Boolean(r.restocked));
                        setAdminNotes(r.admin_notes || '');
                        setError('');
                      }}
                    >
                      Manage
                    </button>
                  </td>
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

      {/* Create Return Request Modal */}
      {createOpen && (
        <Modal open title="Log Product Return Request" onClose={() => setCreateOpen(false)} wide>
          <form className="sz-form" onSubmit={handleCreate}>
            <div>
              <label>Select Order *</label>
              <select
                required
                value={newForm.orderId}
                onChange={(e) => {
                  const ord = orders.find((o) => String(o.id) === e.target.value);
                  const firstEligibleItem = ord?.items?.find((it) => it.remaining_returnable_quantity > 0);
                  setNewForm((prev) => ({
                    ...prev,
                    orderId: e.target.value,
                    orderItemId: firstEligibleItem ? firstEligibleItem.id : '',
                    returnedQuantity: 1,
                  }));
                }}
              >
                <option value="">-- Choose an order --</option>
                {orders
                  .filter((o) => (o.items || []).some((it) => it.remaining_returnable_quantity > 0))
                  .map((o) => (
                    <option key={o.id} value={o.id}>
                      {o.order_number || o.id} — {o.customer_name} ({o.items?.length || 0} item(s))
                    </option>
                  ))}
              </select>
            </div>

            {selectedOrder && (
              <div>
                <label>Select Purchased Item *</label>
                <select
                  required
                  value={newForm.orderItemId}
                  onChange={(e) =>
                    setNewForm((prev) => ({ ...prev, orderItemId: e.target.value, returnedQuantity: 1 }))
                  }
                >
                  <option value="">-- Choose order item --</option>
                  {(selectedOrder.items || []).map((it) => (
                    <option
                      key={it.id}
                      value={it.id}
                      disabled={it.remaining_returnable_quantity <= 0}
                    >
                      {it.product_name} ({money(it.price)}) — Purchased: {it.purchased_quantity} | Remaining
                      Returnable: {it.remaining_returnable_quantity}
                    </option>
                  ))}
                </select>
              </div>
            )}

            {selectedOrderItem && (
              <div
                style={{
                  padding: 12,
                  borderRadius: 10,
                  background: '#f8fafc',
                  border: '1px solid var(--border)',
                  fontSize: 12,
                  display: 'flex',
                  alignItems: 'center',
                  gap: 12,
                }}
              >
                {selectedOrderItem.product_image && (
                  <img
                    src={selectedOrderItem.product_image}
                    alt={selectedOrderItem.product_name}
                    style={{ width: 44, height: 44, objectFit: 'cover', borderRadius: 8 }}
                  />
                )}
                <div>
                  <div style={{ fontWeight: 700 }}>{selectedOrderItem.product_name}</div>
                  <div>
                    Unit Price: <strong>{money(selectedOrderItem.price)}</strong> • Purchased:{' '}
                    <strong>{selectedOrderItem.purchased_quantity}</strong> • Remaining Returnable:{' '}
                    <strong style={{ color: '#059669' }}>
                      {selectedOrderItem.remaining_returnable_quantity}
                    </strong>
                  </div>
                </div>
              </div>
            )}

            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 12 }}>
              <div>
                <label>Quantity to Return *</label>
                <input
                  type="number"
                  min={1}
                  max={selectedOrderItem ? selectedOrderItem.remaining_returnable_quantity : 1}
                  required
                  value={newForm.returnedQuantity}
                  onChange={(e) => setNewForm({ ...newForm, returnedQuantity: e.target.value })}
                />
              </div>
              <div>
                <label>Computed Return Value</label>
                <input
                  type="text"
                  readOnly
                  value={
                    selectedOrderItem
                      ? money(Number(selectedOrderItem.price || 0) * Number(newForm.returnedQuantity || 0))
                      : '₹0'
                  }
                />
              </div>
            </div>

            <div>
              <label>Return Reason *</label>
              <textarea
                rows={2}
                required
                placeholder="e.g. Spoiled item, wrong weight delivered, bruised fruit..."
                value={newForm.reason}
                onChange={(e) => setNewForm({ ...newForm, reason: e.target.value })}
              />
            </div>

            <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 13 }}>
              <input
                type="checkbox"
                checked={newForm.createRefund}
                onChange={(e) => setNewForm({ ...newForm, createRefund: e.target.checked })}
              />
              Also create a pending Refund Request (capped at remaining order refundable amount)
            </label>

            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 8 }}>
              <button type="button" className="btn btn-secondary" onClick={() => setCreateOpen(false)}>
                Cancel
              </button>
              <button type="submit" className="btn btn-primary" disabled={submitting}>
                {submitting ? 'Submitting...' : 'Create Return Request'}
              </button>
            </div>
          </form>
        </Modal>
      )}

      {/* Manage Return Status & Restock Modal */}
      {inspectReturn && (
        <Modal open title={`Manage Return ${inspectReturn.id}`} onClose={() => setInspectReturn(null)}>
          <form className="sz-form" onSubmit={handleUpdate}>
            <div style={{ fontSize: 13, lineHeight: 1.6 }}>
              <strong>Order:</strong> {inspectReturn.order_number || inspectReturn.order_id}
              <br />
              <strong>Product:</strong> {inspectReturn.product_name} ({inspectReturn.returned_quantity} of{' '}
              {inspectReturn.purchased_quantity} units • {money(inspectReturn.refund_amount)})
              <br />
              <strong>Customer:</strong> {inspectReturn.customer_name} ({inspectReturn.customer_phone})
              <br />
              <strong>Reason:</strong> {inspectReturn.reason}
            </div>

            <div>
              <label>Return Status</label>
              <select value={nextStatus} onChange={(e) => setNextStatus(e.target.value)}>
                {RETURN_STATUS_OPTIONS.map((opt) => (
                  <option key={opt.id} value={opt.id}>
                    {opt.label}
                  </option>
                ))}
              </select>
            </div>

            {!inspectReturn.restocked && nextStatus !== 'rejected' && (
              <label style={{ display: 'flex', alignItems: 'center', gap: 8, fontSize: 13 }}>
                <input
                  type="checkbox"
                  checked={restockInventory || nextStatus === 'restocked'}
                  onChange={(e) => setRestockInventory(e.target.checked)}
                />
                Restore {inspectReturn.returned_quantity} returned unit(s) back into product stock
              </label>
            )}

            {inspectReturn.restocked && (
              <div className="sz-alert ok">
                Inventory has already been restocked for this return (locked to prevent double-counting).
              </div>
            )}

            <div>
              <label>Admin Notes</label>
              <textarea rows={2} value={adminNotes} onChange={(e) => setAdminNotes(e.target.value)} />
            </div>

            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8, marginTop: 8 }}>
              <button type="button" className="btn btn-secondary" onClick={() => setInspectReturn(null)}>
                Cancel
              </button>
              <button type="submit" className="btn btn-primary" disabled={saving}>
                {saving ? 'Updating...' : 'Save Return Status'}
              </button>
            </div>
          </form>
        </Modal>
      )}
    </div>
  );
}
