/**
 * NotificationPanel — Last 7 Days + Real-time Store Activity Feed
 */
import React, { useMemo, useState } from 'react';

const FILTERS = [
  { id: 'all', label: 'All' },
  { id: 'orders', label: 'Orders' },
  { id: 'wallet', label: 'Wallet' },
  { id: 'customers', label: 'Users' },
  { id: 'support', label: 'Support' },
  { id: 'alerts', label: 'Alerts' },
];

function formatActivityTime(iso) {
  if (!iso) return '';
  const date = new Date(iso);
  const diff = Date.now() - date.getTime();
  const s = Math.floor(diff / 1000);
  if (s < 10) return 'just now';
  if (s < 60) return `${s}s ago`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m}m ago`;
  const h = Math.floor(m / 60);
  if (h < 24) return `${h}h ago`;
  const d = Math.floor(h / 24);
  const shortDate = date.toLocaleDateString(undefined, { month: 'short', day: 'numeric' });
  const shortTime = date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
  return `${d}d ago · ${shortDate}, ${shortTime}`;
}

export default function NotificationPanel({
  notifications = [],
  unreadCount = 0,
  loading = false,
  onRefresh,
  markAsRead,
  markAllRead,
  clearAll,
}) {
  const [filter, setFilter] = useState('all');

  const visibleItems = useMemo(() => {
    if (filter === 'all') return notifications;
    return notifications.filter((n) => n.category === filter);
  }, [notifications, filter]);

  return (
    <div className="sz-notif-panel sz-card">
      {/* Header */}
      <div className="sz-notif-header">
        <div className="sz-notif-title-row">
          <span className="sz-notif-title-icon">🔔</span>
          <strong className="sz-notif-title">Activity Feed</strong>
          <span className="sz-notif-range-pill">Last 7 Days</span>
          {unreadCount > 0 && (
            <span className="sz-notif-unread-badge">{unreadCount} new</span>
          )}
        </div>
        <div className="sz-notif-actions">
          {onRefresh && (
            <button
              type="button"
              className="sz-notif-action-btn"
              title="Refresh last 7 days activity"
              onClick={onRefresh}
              disabled={loading}
            >
              {loading ? '…' : '↻'}
            </button>
          )}
          {unreadCount > 0 && (
            <button
              type="button"
              className="sz-notif-action-btn"
              onClick={markAllRead}
            >
              Mark read
            </button>
          )}
          {notifications.length > 0 && (
            <button
              type="button"
              className="sz-notif-action-btn sz-notif-action-clear"
              onClick={clearAll}
            >
              Clear
            </button>
          )}
        </div>
      </div>

      {/* Category Filter Strip */}
      <div className="sz-notif-filters">
        {FILTERS.map((f) => {
          const count =
            f.id === 'all'
              ? notifications.length
              : notifications.filter((n) => n.category === f.id).length;
          return (
            <button
              key={f.id}
              type="button"
              className={`sz-notif-filter-btn${filter === f.id ? ' active' : ''}`}
              onClick={() => setFilter(f.id)}
            >
              <span>{f.label}</span>
              <span className="sz-notif-filter-count">{count}</span>
            </button>
          );
        })}
      </div>

      {/* Scrollable 7-Day Feed */}
      <div className="sz-notif-list">
        {loading && notifications.length === 0 ? (
          <div className="sz-notif-empty">
            <div className="sz-notif-empty-icon">⏳</div>
            <div>Loading last 7 days activity…</div>
          </div>
        ) : visibleItems.length === 0 ? (
          <div className="sz-notif-empty">
            <div className="sz-notif-empty-icon">🔕</div>
            <div>No activity in last 7 days</div>
            <div className="sz-notif-empty-sub">
              Orders, wallet transactions, users, and support activity will appear here
            </div>
          </div>
        ) : (
          visibleItems.map((n) => (
            <div
              key={n.id}
              className={`sz-notif-item${n.read ? '' : ' unread'}`}
              style={{ '--notif-accent': n.accentColor || 'var(--brand)' }}
              onClick={() => markAsRead && markAsRead(n.id)}
            >
              <div className="sz-notif-accent-bar" />
              <div className="sz-notif-icon-wrap">
                <span className="sz-notif-icon">{n.icon}</span>
              </div>
              <div className="sz-notif-content">
                <div className="sz-notif-row-top">
                  <span className="sz-notif-item-title">{n.title}</span>
                  <div className="sz-notif-row-meta">
                    {n.tag && <span className="sz-notif-tag">{n.tag}</span>}
                    {!n.read && <span className="sz-notif-dot" />}
                  </div>
                </div>
                <div className="sz-notif-body">{n.body}</div>
                <div className="sz-notif-time">{formatActivityTime(n.timestamp)}</div>
              </div>
            </div>
          ))
        )}
      </div>
    </div>
  );
}
