import React, { useEffect, useMemo, useState } from 'react';
import { supabase } from '../supabase';
import { money, orderTotal, startOfDay, startOfMonth } from '../utils/admin';
import { PageHead, Stat, Empty } from '../components/ui';
import NotificationPanel from '../components/NotificationPanel';

function toLocalDateKey(input) {
  const d = input instanceof Date ? input : new Date(input);
  if (Number.isNaN(d.getTime())) return '';
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, '0');
  const day = String(d.getDate()).padStart(2, '0');
  return `${y}-${m}-${day}`;
}

function buildSmoothCurvePath(points, minY, maxY) {
  if (!points.length) return '';
  if (points.length === 1) return `M ${points[0].x} ${points[0].y}`;
  const clampY = (val) => Math.max(minY, Math.min(maxY, val));
  let d = `M ${points[0].x.toFixed(1)} ${points[0].y.toFixed(1)}`;
  for (let i = 0; i < points.length - 1; i++) {
    const p0 = points[Math.max(0, i - 1)];
    const p1 = points[i];
    const p2 = points[i + 1];
    const p3 = points[Math.min(points.length - 1, i + 2)];
    const cp1x = p1.x + (p2.x - p0.x) / 6;
    const cp1y = clampY(p1.y + (p2.y - p0.y) / 6);
    const cp2x = p2.x - (p3.x - p1.x) / 6;
    const cp2y = clampY(p2.y - (p3.y - p1.y) / 6);
    d += ` C ${cp1x.toFixed(1)} ${cp1y.toFixed(1)}, ${cp2x.toFixed(1)} ${cp2y.toFixed(1)}, ${p2.x.toFixed(1)} ${p2.y.toFixed(1)}`;
  }
  return d;
}

export default function Dashboard({
  onNavigate,
  notifications,
  unreadCount,
  notifLoading,
  refreshNotifications,
  markAsRead,
  markAllRead,
  clearAll,
}) {
  const [loading, setLoading] = useState(true);
  const [orders, setOrders] = useState([]);
  const [products, setProducts] = useState([]);
  const [variants, setVariants] = useState([]);
  const [riders, setRiders] = useState([]);
  const [sessions, setSessions] = useState([]);
  const [loadError, setLoadError] = useState('');
  const [chartFilter, setChartFilter] = useState('all'); // all | online | cod
  const [hoveredDay, setHoveredDay] = useState(null);

  useEffect(() => {
    const fetchData = async () => {
      setLoading(true);
      setLoadError('');
      try {
        const [o, p, v, r, s] = await Promise.all([
          supabase.from('orders').select('*, order_items(*)').order('created_at', { ascending: false }),
          supabase.from('products').select('id, name, status, is_organic, is_new_launch, image_url, categories(name)'),
          supabase.from('product_variants').select('*, products(id, name)'),
          supabase.from('delivery_partners').select('*'),
          supabase.from('user_sessions').select('*'),
        ]);
        const err = o.error || p.error || v.error || r.error || s.error;
        if (err) setLoadError(err.message);
        setOrders(o.data || []);
        setProducts(p.data || []);
        setVariants(v.data || []);
        setRiders(r.data || []);
        setSessions(s.data || []);
      } catch (err) {
        setLoadError(err.message || 'Failed to fetch dashboard data');
      }
      setLoading(false);
    };

    fetchData();

    // Subscribe to user sessions & live orders real-time changes
    const ch = supabase
      .channel('live-sessions-dashboard')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'user_sessions' }, async () => {
        const { data } = await supabase.from('user_sessions').select('*');
        if (data) setSessions(data);
      })
      .on('postgres_changes', { event: '*', schema: 'public', table: 'orders' }, async () => {
        const { data } = await supabase
          .from('orders')
          .select('*, order_items(*)')
          .order('created_at', { ascending: false });
        if (data) setOrders(data);
      })
      .subscribe();

    return () => {
      supabase.removeChannel(ch);
    };
  }, []);

  const stats = useMemo(() => {
    const today = startOfDay();
    const month = startOfMonth();
    let todayOrders = 0;
    let pending = 0;
    let delivered = 0;
    let revToday = 0;
    let revMonth = 0;

    // 7-day revenue, earned & payment velocity map (using local calendar dates)
    const dayMap = {};
    for (let i = 6; i >= 0; i--) {
      const d = new Date();
      d.setDate(d.getDate() - i);
      const key = toLocalDateKey(d);
      dayMap[key] = {
        key,
        label: d.toLocaleDateString(undefined, { weekday: 'short' }),
        shortDate: d.toLocaleDateString('en-IN', { day: 'numeric', month: 'short' }),
        amount: 0,
        earned: 0,
        count: 0,
        onlineAmount: 0,
        onlineEarned: 0,
        onlineCount: 0,
        codAmount: 0,
        codEarned: 0,
        codCount: 0,
        walletAmount: 0,
      };
    }

    // Top selling product frequency
    const productSales = {};

    orders.forEach((o) => {
      const created = new Date(o.created_at);
      const total = Number(o.total || orderTotal(o) || 0);
      const st = String(o.order_status || '').toLowerCase();
      const pm = String(o.payment_method || '').toUpperCase();
      const isCancelled = st === 'cancelled' || st === 'rejected' || st === 'failed';
      const isDelivered = st === 'delivered';
      const isCod = pm === 'COD' || pm.includes('CASH');
      const isWallet = pm.includes('WALLET');

      if (created >= today && !isCancelled) todayOrders += 1;
      if (st === 'placed' || st === 'pending') pending += 1;
      if (isDelivered) {
        delivered += 1;
        if (created >= today) revToday += total;
        if (created >= month) revMonth += total;
      }

      const key = toLocalDateKey(created);
      if (dayMap[key] && !isCancelled) {
        dayMap[key].amount += total;
        dayMap[key].count += 1;
        if (isDelivered) dayMap[key].earned += total;

        if (isCod) {
          dayMap[key].codAmount += total;
          dayMap[key].codCount += 1;
          if (isDelivered) dayMap[key].codEarned += total;
        } else {
          dayMap[key].onlineAmount += total;
          dayMap[key].onlineCount += 1;
          if (isDelivered) dayMap[key].onlineEarned += total;
          if (isWallet) dayMap[key].walletAmount += total;
        }
      }

      if (!isCancelled) {
        (o.order_items || []).forEach((it) => {
          const name = it.product_name || 'Produce';
          productSales[name] = (productSales[name] || 0) + (it.quantity || 1);
        });
      }
    });

    let lowStock = 0;
    let outOfStock = 0;
    variants.forEach((v) => {
      const stock = v.stock_total || 0;
      if (stock <= 0) outOfStock += 1;
      else if (stock < 10) lowStock += 1;
    });

    const productCatalogMap = new Map();
    products.forEach((p) => {
      const key = String(p.name || '').trim().toLowerCase();
      if (key) productCatalogMap.set(key, p);
    });

    const sortedTopProducts = Object.entries(productSales)
      .sort((a, b) => b[1] - a[1])
      .slice(0, 6)
      .map(([name, qty]) => {
        const match = productCatalogMap.get(String(name).trim().toLowerCase());
        return {
          name,
          qty,
          imageUrl: match?.image_url || '',
          category: match?.categories?.name || 'Fresh Produce',
        };
      });

    const activeRiders = riders.filter((r) => r.status === 'available' || r.status === 'on_delivery').length;

    // Derived active online customers in last 5 minutes
    const now = new Date();
    const activeThreshold = 5 * 60 * 1000;
    const onlineUsers = sessions.filter(
      (s) => (now - new Date(s.last_active_at)) < activeThreshold
    ).length;

    return {
      todayOrders,
      pending,
      delivered,
      revToday,
      revMonth,
      dayChart: Object.values(dayMap),
      lowStock,
      outOfStock,
      topProducts: sortedTopProducts,
      activeRiders,
      onlineUsers,
    };
  }, [orders, products, variants, riders, sessions]);

  const maxTopProductQty = Math.max(1, ...stats.topProducts.map((p) => p.qty || 1));

  // Derive real 7-day summary & chart series based on selected payment channel filter
  const chartData = useMemo(() => {
    const totals = stats.dayChart.reduce(
      (acc, d) => {
        acc.booked += d.amount;
        acc.earned += d.earned;
        acc.online += d.onlineAmount;
        acc.cod += d.codAmount;
        acc.wallet += d.walletAmount;
        acc.orders += d.count;
        return acc;
      },
      { booked: 0, earned: 0, online: 0, cod: 0, wallet: 0, orders: 0 }
    );

    const series = stats.dayChart.map((d) => {
      if (chartFilter === 'online') {
        return { ...d, barTotal: d.onlineAmount, barEarned: d.onlineEarned, lineOrders: d.onlineCount };
      }
      if (chartFilter === 'cod') {
        return { ...d, barTotal: d.codAmount, barEarned: d.codEarned, lineOrders: d.codCount };
      }
      return { ...d, barTotal: d.amount, barEarned: d.earned, lineOrders: d.count };
    });

    const maxAmt = Math.max(100, ...series.map((d) => d.barTotal));
    const maxOrders = Math.max(1, ...series.map((d) => d.lineOrders));

    const chartLeft = 44;
    const chartRight = 602;
    const chartTop = 22;
    const chartBottom = 172;
    const plotH = chartBottom - chartTop;
    const colW = (chartRight - chartLeft) / series.length;

    const points = series.map((d, idx) => {
      const cx = chartLeft + colW * idx + colW / 2;
      const totalH = d.barTotal > 0 ? Math.max(6, (d.barTotal / maxAmt) * plotH) : 0;
      const earnedH = d.barEarned > 0 ? Math.max(5, (d.barEarned / maxAmt) * plotH) : 0;
      const lineY =
        d.lineOrders > 0
          ? chartBottom - Math.max(10, (d.lineOrders / maxOrders) * (plotH - 12))
          : chartBottom;
      return {
        ...d,
        idx,
        cx,
        colW,
        totalH,
        earnedH,
        barY: chartBottom - totalH,
        earnedY: chartBottom - earnedH,
        lineY,
      };
    });

    const curvePath = buildSmoothCurvePath(
      points.map((p) => ({ x: p.cx, y: p.lineY })),
      chartTop,
      chartBottom
    );
    const areaPath =
      points.length > 1
        ? `${curvePath} L ${points[points.length - 1].cx.toFixed(1)} ${chartBottom} L ${points[0].cx.toFixed(1)} ${chartBottom} Z`
        : '';

    return {
      totals,
      series: points,
      maxAmt,
      maxOrders,
      chartLeft,
      chartRight,
      chartTop,
      chartBottom,
      curvePath,
      areaPath,
    };
  }, [stats.dayChart, chartFilter]);

  const activePoint =
    hoveredDay != null && chartData.series[hoveredDay] ? chartData.series[hoveredDay] : null;

  return (
    <div>
      <PageHead
        title="Live Store Command Center"
        subtitle="Real-time revenue, incoming orders velocity, inventory health, and fleet status"
        actions={
          <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
            <button
              type="button"
              className="btn btn-primary"
              onClick={() => onNavigate && onNavigate('notifications')}
            >
              🔔 Send Push Notification
            </button>
            {stats.pending > 0 && (
              <button
                type="button"
                className="btn btn-warn"
                onClick={() => onNavigate && onNavigate('orders')}
              >
                🚨 {stats.pending} Orders Need Packing
              </button>
            )}
          </div>
        }
      />

      {loadError && <div className="sz-alert error">{loadError}</div>}

      {/* KPI Metric Cards */}
      <div
        style={{
          display: 'grid',
          gridTemplateColumns: 'repeat(auto-fit, minmax(210px, 1fr))',
          gap: 16,
          marginBottom: 20,
        }}
      >
        <Stat label="Today's Revenue" value={money(stats.revToday)} sub="Completed deliveries" icon="💰" />
        <Stat label="Active Orders Today" value={stats.todayOrders} sub={`${stats.pending} pending packing`} icon="🛍️" />
        <Stat label="Active Customers" value={`${stats.onlineUsers} Online`} sub="Browsing app right now" icon="⚡" />
        <Stat label="Month Revenue" value={money(stats.revMonth)} sub="Gross merchandise value" icon="📈" />
        <Stat label="Live Active Fleet" value={`${stats.activeRiders} Riders`} sub="On shift right now" icon="🛵" />
        <Stat
          label="Low / Out of Stock"
          value={`${stats.lowStock + stats.outOfStock} Items`}
          sub={`${stats.outOfStock} completely empty`}
          icon="⚠️"
        />
      </div>

      <div className="sz-dash-mid-grid">
        {/* 7-Day Revenue, Payments & Order Velocity Combo Chart (Bars + Smooth Curve) */}
        <div className="sz-card sz-chart-card">
          <div className="sz-chart-card-head">
            <div>
              <strong style={{ fontSize: 15, color: '#102315', display: 'block' }}>
                📊 7-Day Sales, Payments &amp; Order Velocity
              </strong>
              <span className="sz-chart-sub">
                Bars: Earned &amp; Sales (₹) · Curve: Orders trend
              </span>
            </div>
            <div className="sz-chart-filters" role="group" aria-label="Payment method filter">
              {[
                { id: 'all', label: 'All' },
                { id: 'online', label: 'Online / UPI' },
                { id: 'cod', label: 'COD' },
              ].map((tab) => (
                <button
                  key={tab.id}
                  type="button"
                  className={`sz-chart-filter-btn${chartFilter === tab.id ? ' active' : ''}`}
                  onClick={() => setChartFilter(tab.id)}
                >
                  {tab.label}
                </button>
              ))}
            </div>
          </div>

          {/* Real 7-Day Payment & Earnings Strip */}
          <div className="sz-chart-summary">
            <div className="sz-chart-metric earned">
              <span className="m-label">Earned (Delivered)</span>
              <strong className="m-val">{money(chartData.totals.earned)}</strong>
            </div>
            <div className="sz-chart-metric online">
              <span className="m-label">Online / Prepaid</span>
              <strong className="m-val">{money(chartData.totals.online)}</strong>
            </div>
            <div className="sz-chart-metric cod">
              <span className="m-label">Cash (COD)</span>
              <strong className="m-val">{money(chartData.totals.cod)}</strong>
            </div>
            <div className="sz-chart-metric count">
              <span className="m-label">7d Orders</span>
              <strong className="m-val">{chartData.totals.orders}</strong>
            </div>
          </div>

          {/* Interactive SVG Combo Chart: Bars + Smooth Curve */}
          <div
            className="sz-chart-svg-wrap"
            onMouseLeave={() => setHoveredDay(null)}
          >
            {activePoint && (
              <div className="sz-chart-tooltip">
                <strong>
                  {activePoint.label}, {activePoint.shortDate}
                </strong>
                <span>
                  Earned: <b>{money(activePoint.earned)}</b> · Total: <b>{money(activePoint.amount)}</b>
                </span>
                <span>
                  Online: <b>{money(activePoint.onlineAmount)}</b> · COD: <b>{money(activePoint.codAmount)}</b> · <b>{activePoint.count}</b> orders
                </span>
              </div>
            )}

            <svg
              viewBox="0 0 640 205"
              className="sz-chart-svg"
              preserveAspectRatio="none"
              role="img"
              aria-label="7-day sales bars and order velocity curve"
            >
              <defs>
                <linearGradient id="szBarGrad" x1="0" y1="0" x2="0" y2="1">
                  <stop offset="0%" stopColor="#16a34a" />
                  <stop offset="100%" stopColor="#0c831f" />
                </linearGradient>
                <linearGradient id="szBookedGrad" x1="0" y1="0" x2="0" y2="1">
                  <stop offset="0%" stopColor="#bbf7d0" />
                  <stop offset="100%" stopColor="#86efac" />
                </linearGradient>
                <linearGradient id="szCurveArea" x1="0" y1="0" x2="0" y2="1">
                  <stop offset="0%" stopColor="#f59e0b" stopOpacity="0.24" />
                  <stop offset="100%" stopColor="#f59e0b" stopOpacity="0.01" />
                </linearGradient>
              </defs>

              {[0, 0.25, 0.5, 0.75, 1].map((t) => {
                const y = chartData.chartBottom - t * (chartData.chartBottom - chartData.chartTop);
                const val = Math.round(t * chartData.maxAmt);
                return (
                  <g key={t}>
                    <line
                      x1={chartData.chartLeft}
                      y1={y}
                      x2={chartData.chartRight}
                      y2={y}
                      stroke={t === 0 ? '#cfe2d3' : '#e6f1e8'}
                      strokeDasharray={t === 0 ? undefined : '4 4'}
                      strokeWidth="1"
                    />
                    {t > 0 && (
                      <text
                        x={chartData.chartLeft - 6}
                        y={y + 3}
                        textAnchor="end"
                        fontSize="10"
                        fill="#6d8072"
                        fontWeight="600"
                      >
                        {val >= 1000 ? `₹${(val / 1000).toFixed(1)}k` : `₹${val}`}
                      </text>
                    )}
                  </g>
                );
              })}

              {chartData.areaPath && (
                <path d={chartData.areaPath} fill="url(#szCurveArea)" />
              )}

              {chartData.series.map((pt) => {
                const isActive = hoveredDay === pt.idx;
                const barW = Math.min(28, pt.colW * 0.42);
                const barX = pt.cx - barW / 2;
                return (
                  <g
                    key={pt.key}
                    style={{ cursor: 'pointer' }}
                    onMouseEnter={() => setHoveredDay(pt.idx)}
                    onClick={() => setHoveredDay(hoveredDay === pt.idx ? null : pt.idx)}
                  >
                    {isActive && (
                      <rect
                        x={pt.cx - pt.colW * 0.44}
                        y={chartData.chartTop - 4}
                        width={pt.colW * 0.88}
                        height={chartData.chartBottom - chartData.chartTop + 8}
                        rx="8"
                        fill="rgba(12, 131, 31, 0.06)"
                      />
                    )}

                    {pt.totalH > 0 && (
                      <rect
                        x={barX}
                        y={pt.barY}
                        width={barW}
                        height={pt.totalH}
                        rx="6"
                        fill="url(#szBookedGrad)"
                      />
                    )}

                    {pt.earnedH > 0 && (
                      <rect
                        x={barX}
                        y={pt.earnedY}
                        width={barW}
                        height={pt.earnedH}
                        rx="6"
                        fill="url(#szBarGrad)"
                      />
                    )}

                    {pt.barTotal > 0 && (
                      <text
                        x={pt.cx}
                        y={Math.max(12, pt.barY - 5)}
                        textAnchor="middle"
                        fontSize="9.5"
                        fontWeight="800"
                        fill="#0c831f"
                      >
                        {pt.barTotal >= 1000
                          ? `₹${(pt.barTotal / 1000).toFixed(1)}k`
                          : `₹${Math.round(pt.barTotal)}`}
                      </text>
                    )}

                    <text
                      x={pt.cx}
                      y={chartData.chartBottom + 15}
                      textAnchor="middle"
                      fontSize="11"
                      fontWeight={isActive ? '800' : '700'}
                      fill={isActive ? '#0c831f' : '#4a5d4f'}
                    >
                      {pt.label}
                    </text>
                    <text
                      x={pt.cx}
                      y={chartData.chartBottom + 27}
                      textAnchor="middle"
                      fontSize="9.5"
                      fontWeight="600"
                      fill="#7f9184"
                    >
                      {pt.shortDate}
                    </text>

                    <rect
                      x={pt.cx - pt.colW / 2}
                      y={0}
                      width={pt.colW}
                      height={205}
                      fill="transparent"
                    />
                  </g>
                );
              })}

              {chartData.curvePath && (
                <path
                  d={chartData.curvePath}
                  fill="none"
                  stroke="#f59e0b"
                  strokeWidth="2.8"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                />
              )}

              {chartData.series.map((pt) => {
                const isActive = hoveredDay === pt.idx;
                return (
                  <g key={`dot-${pt.key}`} style={{ pointerEvents: 'none' }}>
                    <circle
                      cx={pt.cx}
                      cy={pt.lineY}
                      r={isActive ? 5.5 : 4}
                      fill="#ffffff"
                      stroke="#f59e0b"
                      strokeWidth={isActive ? '3' : '2.5'}
                    />
                    {pt.lineOrders > 0 && (
                      <text
                        x={pt.cx + 7}
                        y={Math.max(12, pt.lineY - 6)}
                        fontSize="9"
                        fontWeight="800"
                        fill="#b45309"
                      >
                        {pt.lineOrders}o
                      </text>
                    )}
                  </g>
                );
              })}
            </svg>
          </div>

          <div className="sz-chart-legend">
            <span><i className="dot earned" /> Earned (Delivered)</span>
            <span><i className="dot booked" /> Pending / Booked</span>
            <span><i className="dot curve" /> Order Curve (Orders)</span>
          </div>
        </div>

        {/* 🔔 Last 7 Days + Live Activity Feed — aligned equal-height with internal scroll */}
        <NotificationPanel
          notifications={notifications || []}
          unreadCount={unreadCount || 0}
          loading={notifLoading}
          onRefresh={refreshNotifications}
          markAsRead={markAsRead}
          markAllRead={markAllRead}
          clearAll={clearAll}
        />
      </div>

      {/* Live Recent Orders Feed */}
      <div className="sz-card" style={{ padding: 20, marginBottom: 20 }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 14 }}>
          <strong style={{ fontSize: 15, color: '#1e293b' }}>
            ⚡ Live Incoming Orders Stream
          </strong>
          <button
            type="button"
            className="btn btn-ghost btn-sm"
            onClick={() => onNavigate && onNavigate('orders')}
          >
            View All in Kanban →
          </button>
        </div>

        {orders.length === 0 ? (
          <Empty message="No customer orders received yet" />
        ) : (
          <div className="sz-table-wrap" style={{ border: 'none' }}>
            <table className="sz-table">
              <thead>
                <tr>
                  <th>Order #</th>
                  <th>Placed At</th>
                  <th>Delivery Address</th>
                  <th>Total Amount</th>
                  <th>Status</th>
                </tr>
              </thead>
              <tbody>
                {orders.slice(0, 6).map((o) => (
                  <tr key={o.id}>
                    <td>
                      <strong style={{ color: '#0c831f' }}>{o.order_number || o.id}</strong>
                    </td>
                    <td style={{ fontSize: 12, color: '#64748b' }}>
                      {new Date(o.created_at).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })}
                    </td>
                    <td style={{ fontSize: 12, maxWidth: 260, whiteSpace: 'nowrap', overflow: 'hidden', textOverflow: 'ellipsis' }}>
                      {o.delivery_address || 'Customer Location'}
                    </td>
                    <td style={{ fontWeight: 800 }}>{money(o.total || orderTotal(o))}</td>
                    <td>
                      <span
                        className="badge"
                        style={{
                          background:
                            o.order_status === 'delivered'
                              ? '#e7f6ea'
                              : o.order_status === 'packing'
                              ? '#fefce8'
                              : '#eff6ff',
                          color:
                            o.order_status === 'delivered'
                              ? '#0c831f'
                              : o.order_status === 'packing'
                              ? '#ca8a04'
                              : '#2563eb',
                          fontWeight: 'bold',
                        }}
                      >
                        {o.order_status?.toUpperCase() || 'PLACED'}
                      </span>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {/* 🔥 Fastest Moving Produce — premium equal-grid cards */}
      <div className="sz-card sz-fast-section">
        <div className="sz-fast-header">
          <div>
            <strong className="sz-fast-title">🔥 Fastest Moving Produce</strong>
            <p className="sz-fast-subtitle">
              Top ordered items ranked by unit velocity across customer orders
            </p>
          </div>
          <div className="sz-fast-header-actions">
            {stats.topProducts.length > 0 && (
              <span className="badge badge-ok">
                Top {stats.topProducts.length} Items
              </span>
            )}
            <button
              type="button"
              className="btn btn-ghost btn-sm"
              onClick={() => onNavigate && onNavigate('products')}
            >
              Manage Catalog →
            </button>
          </div>
        </div>

        {stats.topProducts.length === 0 ? (
          <Empty text="No sales data recorded yet" />
        ) : (
          <div className="sz-fast-grid">
            {stats.topProducts.map((item, idx) => {
              const velocityPct = Math.max(14, Math.round((item.qty / maxTopProductQty) * 100));
              const rankClass =
                idx === 0 ? 'gold' : idx === 1 ? 'silver' : idx === 2 ? 'bronze' : 'mint';
              return (
                <div key={item.name} className="sz-fast-card">
                  <div className="sz-fast-card-top">
                    <div className="sz-fast-card-id">
                      <span className={`sz-fast-rank ${rankClass}`}>#{idx + 1}</span>
                      {item.imageUrl ? (
                        <img
                          src={item.imageUrl}
                          alt={item.name}
                          className="sz-fast-thumb"
                          loading="lazy"
                        />
                      ) : (
                        <div className="sz-fast-thumb-ph" aria-hidden="true">🥬</div>
                      )}
                      <div className="sz-fast-meta">
                        <strong className="sz-fast-name" title={item.name}>
                          {item.name}
                        </strong>
                        <span className="sz-fast-cat">{item.category}</span>
                      </div>
                    </div>
                    <span className="sz-fast-sold">{item.qty} sold</span>
                  </div>

                  <div className="sz-fast-progress-wrap">
                    <div className="sz-fast-progress-meta">
                      <span>{idx === 0 ? '🏆 Top Seller' : 'Order Velocity'}</span>
                      <span>{velocityPct}%</span>
                    </div>
                    <div className="sz-fast-progress-track">
                      <div
                        className="sz-fast-progress-fill"
                        style={{ width: `${velocityPct}%` }}
                      />
                    </div>
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
}
