import React from 'react';

export function Modal({ open = true, title, onClose, children, wide }) {
  if (open === false) return null;
  return (
    <div className="sz-modal-backdrop" onClick={onClose}>
      <div
        className="sz-modal"
        style={wide ? { width: 'min(720px, 100%)' } : undefined}
        onClick={(e) => e.stopPropagation()}
      >
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8 }}>
          <h3 style={{ margin: 0 }}>{title}</h3>
          <button type="button" className="btn btn-ghost btn-sm" onClick={onClose}>
            Close
          </button>
        </div>
        {children}
      </div>
    </div>
  );
}

export function Empty({ text, message }) {
  return (
    <div className="sz-empty">
      <div className="sz-empty-icon" aria-hidden="true">🥬</div>
      <div>{text || message || 'No data yet'}</div>
    </div>
  );
}

export function MissingTable({ name }) {
  return (
    <div className="sz-alert info">
      Table <strong>{name}</strong> is not available in your Supabase project yet. Other modules using
      existing tables still work. Add this table in Supabase when you are ready — the UI is ready.
    </div>
  );
}

export function PageHead({ title, subtitle, actions }) {
  return (
    <div className="sz-page-head">
      <div>
        <h2 className="sz-page-title">{title}</h2>
        {subtitle && <p className="sz-page-subtitle">{subtitle}</p>}
      </div>
      {actions && <div className="sz-page-actions">{actions}</div>}
    </div>
  );
}

export function Stat({ label, value, tone = 'green', sub, icon }) {
  return (
    <div className={`sz-stat ${tone}`}>
      <div className="sz-stat-head">
        <div className="label">{label}</div>
        {icon && <span className="sz-stat-icon" aria-hidden="true">{icon}</span>}
      </div>
      <div className="value">{value}</div>
      {sub && <div className="sz-stat-sub">{sub}</div>}
    </div>
  );
}
