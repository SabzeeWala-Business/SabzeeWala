import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { PageHead, Stat, Modal, Empty } from '../components/ui';
import { statusPill } from '../utils/admin';
import {
  fetchReviewsData,
  moderateReviewRecord,
  deleteReviewRecord,
} from '../utils/commerceOps';

const PAGE_SIZE = 15;

function renderStars(rating) {
  const n = Math.max(0, Math.min(5, Math.round(Number(rating || 0))));
  return (
    <span aria-label={`${n} out of 5 stars`} style={{ color: '#f59e0b', fontWeight: 700, letterSpacing: 1 }}>
      {'★'.repeat(n)}
      <span style={{ color: '#d1d5db' }}>{'★'.repeat(5 - n)}</span>
    </span>
  );
}

export default function ReviewsPage() {
  const [reviews, setReviews] = useState([]);
  const [products, setProducts] = useState([]);
  const [tableMissing, setTableMissing] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState('');
  const [ok, setOk] = useState('');

  // Filters & pagination
  const [search, setSearch] = useState('');
  const [statusFilter, setStatusFilter] = useState('all');
  const [productFilter, setProductFilter] = useState('all');
  const [ratingFilter, setRatingFilter] = useState('all');
  const [page, setPage] = useState(1);

  // Moderation modal
  const [selected, setSelected] = useState(null);
  const [moderationNote, setModerationNote] = useState('');
  const [saving, setSaving] = useState(false);

  const load = useCallback(async () => {
    setLoading(true);
    setError('');
    try {
      const res = await fetchReviewsData();
      setTableMissing(Boolean(res.tableMissing));
      setReviews(res.reviews || []);
      setProducts(res.products || []);
    } catch (err) {
      setError(err.message || 'Failed to load customer reviews.');
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  const stats = useMemo(() => {
    const total = reviews.length;
    const pending = reviews.filter((r) => String(r.status).toLowerCase() === 'pending').length;
    const approved = reviews.filter((r) => String(r.status).toLowerCase() === 'approved').length;
    const avg =
      total > 0
        ? (reviews.reduce((s, r) => s + Number(r.rating || 0), 0) / total).toFixed(1)
        : '—';
    return { total, pending, approved, avg };
  }, [reviews]);

  const filtered = useMemo(() => {
    const q = search.trim().toLowerCase();
    return reviews.filter((r) => {
      if (statusFilter !== 'all' && String(r.status).toLowerCase() !== statusFilter) return false;
      if (productFilter !== 'all' && String(r.product_id) !== String(productFilter)) return false;
      if (ratingFilter !== 'all' && Number(r.rating) !== Number(ratingFilter)) return false;
      if (!q) return true;
      return (
        String(r.customer_name || '').toLowerCase().includes(q) ||
        String(r.customer_phone || '').toLowerCase().includes(q) ||
        String(r.product_name || '').toLowerCase().includes(q) ||
        String(r.comment || '').toLowerCase().includes(q) ||
        String(r.order_id || '').toLowerCase().includes(q)
      );
    });
  }, [reviews, search, statusFilter, productFilter, ratingFilter]);

  const totalPages = Math.max(1, Math.ceil(filtered.length / PAGE_SIZE));
  const paginated = useMemo(() => {
    const safePage = Math.min(page, totalPages);
    const start = (safePage - 1) * PAGE_SIZE;
    return filtered.slice(start, start + PAGE_SIZE);
  }, [filtered, page, totalPages]);

  useEffect(() => {
    setPage(1);
  }, [search, statusFilter, productFilter, ratingFilter]);

  const handleModerate = async (reviewId, nextStatus, note = '') => {
    setSaving(true);
    setError('');
    setOk('');
    try {
      await moderateReviewRecord(reviewId, nextStatus, note);
      setOk(`Review ${reviewId} marked as ${nextStatus}.`);
      setSelected(null);
      await load();
    } catch (err) {
      setError(err.message || 'Failed to update review status.');
    } finally {
      setSaving(false);
    }
  };

  const handleDelete = async (reviewId) => {
    if (!window.confirm('Permanently delete this customer review? This cannot be undone.')) return;
    setError('');
    setOk('');
    try {
      await deleteReviewRecord(reviewId);
      setOk('Review removed successfully.');
      if (selected?.id === reviewId) setSelected(null);
      await load();
    } catch (err) {
      setError(err.message || 'Failed to delete review.');
    }
  };

  return (
    <div>
      <PageHead
        title="Customer Reviews"
        subtitle="Moderate product ratings, verify order linkage, and remove inappropriate reviews."
        actions={
          <button type="button" className="btn btn-secondary btn-sm" onClick={load}>
            Refresh
          </button>
        }
      />

      {tableMissing && (
        <div className="sz-alert warn" style={{ marginBottom: 16 }}>
          <strong>Database Setup Required:</strong> Table <code>public.reviews</code> has not been created in
          Supabase yet. Run the <code>reviews</code> table DDL from{' '}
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
        <Stat label="Total Reviews" value={stats.total} sub="Verified database entries" tone="blue" />
        <Stat label="Pending Moderation" value={stats.pending} sub="Awaiting review" tone="amber" />
        <Stat label="Approved" value={stats.approved} sub="Published on catalog" tone="green" />
        <Stat label="Average Rating" value={stats.avg} sub="Across submitted reviews" tone="purple" />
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
          placeholder="Search by customer, phone, product, order ID, or comment..."
          value={search}
          onChange={(e) => setSearch(e.target.value)}
          style={{
            flex: 1,
            minWidth: 220,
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
          <option value="pending">Pending</option>
          <option value="approved">Approved</option>
          <option value="rejected">Rejected</option>
        </select>
        <select
          value={productFilter}
          onChange={(e) => setProductFilter(e.target.value)}
          style={{
            padding: '8px 10px',
            borderRadius: 8,
            border: '1px solid var(--border)',
            fontSize: 13,
            maxWidth: 220,
          }}
        >
          <option value="all">All Products ({products.length})</option>
          {products.map((p) => (
            <option key={p.id} value={p.id}>
              {p.name}
            </option>
          ))}
        </select>
        <select
          value={ratingFilter}
          onChange={(e) => setRatingFilter(e.target.value)}
          style={{ padding: '8px 10px', borderRadius: 8, border: '1px solid var(--border)', fontSize: 13 }}
        >
          <option value="all">All Ratings</option>
          <option value="5">5 Stars</option>
          <option value="4">4 Stars</option>
          <option value="3">3 Stars</option>
          <option value="2">2 Stars</option>
          <option value="1">1 Star</option>
        </select>
      </div>

      {/* Reviews Table */}
      <div className="sz-table-wrap">
        {loading ? (
          <div style={{ padding: 24 }}>Loading customer reviews...</div>
        ) : filtered.length === 0 ? (
          <Empty
            text={
              tableMissing
                ? 'Waiting for public.reviews table creation in Supabase.'
                : reviews.length === 0
                  ? 'No customer product reviews submitted yet.'
                  : 'No reviews match your current filters.'
            }
          />
        ) : (
          <table className="sz-table">
            <thead>
              <tr>
                <th>Product</th>
                <th>Customer</th>
                <th>Rating</th>
                <th>Review</th>
                <th>Order</th>
                <th>Status</th>
                <th>Date</th>
                <th>Actions</th>
              </tr>
            </thead>
            <tbody>
              {paginated.map((r) => (
                <tr key={r.id}>
                  <td>
                    <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                      {r.product_image ? (
                        <img
                          src={r.product_image}
                          alt={r.product_name}
                          style={{
                            width: 38,
                            height: 38,
                            objectFit: 'cover',
                            borderRadius: 8,
                            border: '1px solid var(--border)',
                          }}
                        />
                      ) : (
                        <div
                          style={{
                            width: 38,
                            height: 38,
                            borderRadius: 8,
                            background: '#f1f5f9',
                            display: 'flex',
                            alignItems: 'center',
                            justifyContent: 'center',
                            fontSize: 16,
                          }}
                        >
                          🥬
                        </div>
                      )}
                      <div>
                        <div style={{ fontWeight: 700, fontSize: 13 }}>{r.product_name}</div>
                        <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>ID: {r.product_id || '—'}</div>
                      </div>
                    </div>
                  </td>
                  <td>
                    <div style={{ fontWeight: 600, fontSize: 13 }}>{r.customer_name}</div>
                    <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>{r.customer_phone}</div>
                  </td>
                  <td>
                    <div>{renderStars(r.rating)}</div>
                    <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>{r.rating}/5</div>
                  </td>
                  <td style={{ maxWidth: 260 }}>
                    {r.title && <div style={{ fontWeight: 700, fontSize: 12 }}>{r.title}</div>}
                    <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>{r.comment || 'No comment text'}</div>
                  </td>
                  <td style={{ fontSize: 12 }}>
                    {r.order_id ? (
                      <span className="badge badge-info">{r.order_number || r.order_id}</span>
                    ) : (
                      <span style={{ color: 'var(--text-muted)' }}>—</span>
                    )}
                  </td>
                  <td>
                    <span className={`pill ${statusPill(r.status)}`}>{r.status}</span>
                  </td>
                  <td style={{ fontSize: 12, color: 'var(--text-muted)', whiteSpace: 'nowrap' }}>
                    {r.created_at ? new Date(r.created_at).toLocaleDateString('en-IN') : '—'}
                  </td>
                  <td>
                    <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
                      {r.status !== 'approved' && (
                        <button
                          type="button"
                          className="btn btn-primary btn-sm"
                          onClick={() => handleModerate(r.id, 'approved')}
                        >
                          Approve
                        </button>
                      )}
                      {r.status !== 'rejected' && (
                        <button
                          type="button"
                          className="btn btn-secondary btn-sm"
                          onClick={() => {
                            setSelected(r);
                            setModerationNote(r.moderation_note || '');
                          }}
                        >
                          Moderate
                        </button>
                      )}
                      <button
                        type="button"
                        className="btn btn-danger btn-sm"
                        onClick={() => handleDelete(r.id)}
                      >
                        Delete
                      </button>
                    </div>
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

      {/* Moderation Detail Modal */}
      {selected && (
        <Modal open title="Moderate Customer Review" onClose={() => setSelected(null)}>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            <div style={{ fontSize: 13 }}>
              <strong>Product:</strong> {selected.product_name}
              <br />
              <strong>Customer:</strong> {selected.customer_name} ({selected.customer_phone})
              <br />
              <strong>Rating:</strong> {renderStars(selected.rating)} ({selected.rating}/5)
              {selected.order_id && (
                <>
                  <br />
                  <strong>Order:</strong> {selected.order_number || selected.order_id}
                </>
              )}
            </div>
            <div style={{ padding: 10, borderRadius: 8, background: '#f8fafc', fontSize: 13 }}>
              {selected.comment || 'No description provided.'}
            </div>
            <div className="sz-field">
              <label>Moderation Note (Optional)</label>
              <textarea
                rows={2}
                placeholder="Reason for approval or rejection..."
                value={moderationNote}
                onChange={(e) => setModerationNote(e.target.value)}
              />
            </div>
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 8 }}>
              <button
                type="button"
                className="btn btn-secondary"
                disabled={saving}
                onClick={() => handleModerate(selected.id, 'rejected', moderationNote)}
              >
                Reject Review
              </button>
              <button
                type="button"
                className="btn btn-primary"
                disabled={saving}
                onClick={() => handleModerate(selected.id, 'approved', moderationNote)}
              >
                Approve Review
              </button>
            </div>
          </div>
        </Modal>
      )}
    </div>
  );
}
