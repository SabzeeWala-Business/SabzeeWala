import React, { useEffect, useState, useMemo, useCallback } from 'react';
import { supabase, getAdminAuthHeaders, getAdminAccessToken, clearOtpSession } from '../supabase';
import { NOTIFICATION_API_URL } from '../config';
import { PageHead, Stat, Empty, Modal } from '../components/ui';
import ImageUploader from '../components/ImageUploader';

const NOTIFICATION_TYPES = [
  { id: 'standard', label: 'Standard Text', icon: '💬' },
  { id: 'promotional', label: 'Promotional', icon: '📣' },
  { id: 'discount', label: 'Discount & Offer', icon: '🏷️' },
  { id: 'product_launch', label: 'New Product Launch', icon: '✨' },
  { id: 'order', label: 'Order Related', icon: '📦' },
  { id: 'delivery', label: 'Delivery Status', icon: '🛵' },
  { id: 'payment', label: 'Payment Related', icon: '💳' },
  { id: 'announcement', label: 'General Announcement', icon: '📢' },
  { id: 'image', label: 'Image Notification', icon: '🖼️' },
  { id: 'action_link', label: 'Clickable Action Link', icon: '🔗' },
];

const DEEP_LINK_SCREENS = [
  { id: 'home', label: 'Home Screen (Catalog & Deals)' },
  { id: 'orders', label: 'My Orders (Live Tracking)' },
  { id: 'offers', label: 'Coupons & Offers Page' },
  { id: 'wallet', label: 'SabzeeWala Wallet' },
  { id: 'categories', label: 'All Categories' },
  { id: 'cart', label: 'Shopping Cart' },
  { id: 'custom_url', label: 'External Action Link / URL' },
];

const QUICK_TEMPLATES = [
  {
    label: '🥭 Fresh Fruits 20% Off',
    notificationType: 'discount',
    title: 'Sweet Mangoes & Fresh Fruits 20% Off! 🥭',
    body: 'Alfonso mangoes, sweet apples, and fresh bananas just arrived. Flat 20% discount today!',
    screen: 'offers',
    actionUrl: '',
  },
  {
    label: '🥬 Morning Harvest',
    notificationType: 'product_launch',
    title: 'Morning Harvest Just In! 🥬',
    body: 'Directly sourced organic leafy greens and crisp vegetables ready for your kitchen.',
    screen: 'categories',
    actionUrl: '',
  },
  {
    label: '⚡ Flash Sale ₹50 Off',
    notificationType: 'promotional',
    title: 'Flash Sale: Flat ₹50 OFF! ⚡',
    body: 'Get ₹50 off on orders above ₹199. Limited to the first 50 shoppers today!',
    screen: 'offers',
    actionUrl: '',
  },
  {
    label: '🛵 Free Delivery Alert',
    notificationType: 'delivery',
    title: 'Free Express Delivery Today! 🛵',
    body: 'Enjoy zero delivery fee on all fresh produce orders today. No minimum cart required!',
    screen: 'home',
    actionUrl: '',
  },
  {
    label: '💳 Wallet Credit Update',
    notificationType: 'payment',
    title: 'Check Your SabzeeWala Wallet! 💳',
    body: 'Instant wallet checkout enabled — pay seamlessly with zero payment failures.',
    screen: 'wallet',
    actionUrl: '',
  },
];

function statusBadgeClass(status) {
  const s = String(status || '').toLowerCase();
  if (s === 'accepted' || s === 'sent' || s === 'delivered') return 'badge-ok';
  if (s === 'partial') return 'badge-warn';
  if (s === 'failed') return 'badge-err';
  return 'badge-info';
}

export default function NotificationsPage({ onReauth }) {
  const [activeTab, setActiveTab] = useState('composer'); // composer | orders | logs

  // Backend & Firebase status
  const [serverStatus, setServerStatus] = useState({
    loading: true,
    firebaseReady: false,
    registeredDevices: 0,
    totalUsers: 0,
    projectId: 'sabzee-wala',
    error: '',
  });
  const [authWarning, setAuthWarning] = useState('');

  // Composer state
  const [audienceMode, setAudienceMode] = useState('single'); // single | multi | broadcast
  const [broadcastScope, setBroadcastScope] = useState('all'); // all | recent_30d
  const [form, setForm] = useState({
    title: 'Fresh Veggies Just Arrived! 🥦',
    body: 'Farm fresh coriander, spinach, tomatoes and more are in stock. Order now for express delivery!',
    notificationType: 'promotional',
    imageUrl: '',
    screen: 'home',
    actionUrl: '',
  });

  // Recipients directory & selection
  const [customers, setCustomers] = useState([]);
  const [loadingCustomers, setLoadingCustomers] = useState(false);
  const [customerSearch, setCustomerSearch] = useState('');
  const [tokenFilter, setTokenFilter] = useState('all'); // all | ready
  const [selectedCustomer, setSelectedCustomer] = useState(null);
  const [selectedUserIds, setSelectedUserIds] = useState([]);

  // Test notification target override (when sending a test while in broadcast/multi mode)
  const [testTargetUserId, setTestTargetUserId] = useState('');

  // Dispatch state
  const [sending, setSending] = useState(false);
  const [sendingTest, setSendingTest] = useState(false);
  const [dispatchResult, setDispatchResult] = useState(null);

  // Logs & inspector state
  const [logs, setLogs] = useState([]);
  const [loadingLogs, setLoadingLogs] = useState(false);
  const [logSearch, setLogSearch] = useState('');
  const [logTypeFilter, setLogTypeFilter] = useState('all');
  const [inspectLog, setInspectLog] = useState(null);

  const backendUrl = NOTIFICATION_API_URL;

  const checkStatus = useCallback(async () => {
    try {
      setServerStatus((prev) => ({ ...prev, loading: true, error: '' }));
      const res = await fetch(`${backendUrl}/api/notifications/status`);
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || 'Failed to check server status');

      setServerStatus({
        loading: false,
        firebaseReady: Boolean(data.firebaseReady),
        registeredDevices: data.registeredDeviceCount || 0,
        totalUsers: data.totalUsersCount || 0,
        projectId: data.projectId || 'sabzee-wala',
        error: '',
      });
    } catch (err) {
      setServerStatus((prev) => ({
        ...prev,
        loading: false,
        firebaseReady: false,
        error: err.message || 'Backend unreachable',
      }));
    }
  }, [backendUrl]);

  const fetchCustomers = useCallback(
    async (searchTerm = '') => {
      setLoadingCustomers(true);
      try {
        const headers = await getAdminAuthHeaders();
        const url = `${backendUrl}/api/notifications/recipients${
          searchTerm.trim() ? `?q=${encodeURIComponent(searchTerm.trim())}` : ''
        }`;
        const res = await fetch(url, { headers });

        if (res.status === 401 || res.status === 403) {
          setAuthWarning(
            'Your admin session needs a fresh login to authorize Push Notification endpoints. Please sign out and sign back in.'
          );
        } else if (res.ok) {
          setAuthWarning('');
          const data = await res.json();
          if (Array.isArray(data.customers)) {
            setCustomers(data.customers);
            setLoadingCustomers(false);
            return;
          }
        }
      } catch {
        // Fallback to direct Supabase query when backend is restarting
      }

      try {
        let query = supabase
          .from('users')
          .select('id, full_name, mobile, email, fcm_token, last_active_time, device_model')
          .order('last_active_time', { ascending: false, nullsFirst: false })
          .limit(150);

        if (searchTerm.trim()) {
          const safe = searchTerm.trim().replace(/[,()]/g, '');
          query = query.or(`full_name.ilike.%${safe}%,mobile.ilike.%${safe}%,id.ilike.%${safe}%`);
        }

        const { data } = await query;
        const normalized = (data || []).map((u) => ({
          id: u.id,
          full_name: u.full_name,
          mobile: u.mobile,
          email: u.email,
          hasToken: typeof u.fcm_token === 'string' && u.fcm_token.trim().length > 10,
          fcmTokenPreview: u.fcm_token ? `...${String(u.fcm_token).slice(-8)}` : null,
          last_active_time: u.last_active_time,
          device_model: u.device_model,
        }));
        setCustomers(normalized);
      } catch {
        // Leave existing customers list unchanged on transient network failure
      } finally {
        setLoadingCustomers(false);
      }
    },
    [backendUrl]
  );

  const loadLogs = useCallback(async () => {
    setLoadingLogs(true);
    try {
      const headers = await getAdminAuthHeaders();
      const res = await fetch(`${backendUrl}/api/notifications/history`, { headers });
      if (res.ok) {
        const data = await res.json();
        if (Array.isArray(data.logs)) {
          setLogs(data.logs);
          setLoadingLogs(false);
          return;
        }
      }
    } catch {
      // Fallback directly to Supabase notifications table
    }

    try {
      const { data } = await supabase
        .from('notifications')
        .select('*')
        .order('created_at', { ascending: false })
        .limit(100);
      setLogs(data || []);
    } catch {
      setLogs([]);
    } finally {
      setLoadingLogs(false);
    }
  }, [backendUrl]);

  useEffect(() => {
    (async () => {
      const token = await getAdminAccessToken();
      if (!token) {
        setAuthWarning('Your current admin session does not have a valid JWT token. Please sign out and sign back in with OTP.');
      }
    })();
    checkStatus();
    fetchCustomers('');
    loadLogs();
  }, [checkStatus, fetchCustomers, loadLogs]);

  // Debounced recipient search against backend
  useEffect(() => {
    const timer = setTimeout(() => {
      fetchCustomers(customerSearch);
    }, 300);
    return () => clearTimeout(timer);
  }, [customerSearch, fetchCustomers]);

  const filteredCustomers = useMemo(() => {
    const q = customerSearch.trim().toLowerCase();
    return customers.filter((c) => {
      if (tokenFilter === 'ready' && !c.hasToken) return false;
      if (!q) return true;
      return (
        String(c.full_name || '').toLowerCase().includes(q) ||
        String(c.mobile || '').toLowerCase().includes(q) ||
        String(c.id || '').toLowerCase().includes(q)
      );
    });
  }, [customers, customerSearch, tokenFilter]);

  const selectedUsersList = useMemo(() => {
    const map = new Map(customers.map((c) => [String(c.id), c]));
    return selectedUserIds.map((id) => map.get(String(id)) || { id, full_name: id, hasToken: false });
  }, [customers, selectedUserIds]);

  const eligibleSelectedCount = useMemo(
    () => selectedUsersList.filter((u) => u.hasToken).length,
    [selectedUsersList]
  );

  const recent30dEligibleCount = useMemo(() => {
    const cutoff = Date.now() - 30 * 24 * 60 * 60 * 1000;
    return customers.filter(
      (c) => c.hasToken && c.last_active_time && new Date(c.last_active_time).getTime() >= cutoff
    ).length;
  }, [customers]);

  const estimatedBroadcastCount =
    broadcastScope === 'recent_30d' ? recent30dEligibleCount : serverStatus.registeredDevices;

  const toggleMultiUser = (userId) => {
    const id = String(userId);
    setSelectedUserIds((prev) =>
      prev.includes(id) ? prev.filter((item) => item !== id) : [...prev, id]
    );
  };

  const selectAllVisibleEligible = () => {
    const visibleIds = filteredCustomers.filter((c) => c.hasToken).map((c) => String(c.id));
    setSelectedUserIds((prev) => Array.from(new Set([...prev, ...visibleIds])));
  };

  const handleDispatch = async (isTest = false) => {
    if (!form.title.trim() || !form.body.trim()) {
      setDispatchResult({
        type: 'error',
        msg: 'Notification Title and Message Body are both required.',
      });
      return;
    }

    if (form.screen === 'custom_url' && form.actionUrl.trim() && !/^(\/|https?:\/\/)/i.test(form.actionUrl.trim())) {
      setDispatchResult({
        type: 'error',
        msg: 'Action link must start with https://, http://, or an app path like /offers.',
      });
      return;
    }

    // Test notifications ALWAYS go only to a single selected/specified customer device, never Broadcast!
    if (isTest) {
      const targetId =
        testTargetUserId.trim() ||
        selectedCustomer?.id ||
        selectedCustomer?.mobile ||
        selectedUserIds[0] ||
        '';
      if (!targetId) {
        setDispatchResult({
          type: 'error',
          msg: 'Please select a test customer (or enter a test customer Mobile / User ID) to send a test push.',
        });
        return;
      }

      setSendingTest(true);
      setDispatchResult(null);
      try {
        const headers = await getAdminAuthHeaders();
        const res = await fetch(`${backendUrl}/api/notifications/send-to-user`, {
          method: 'POST',
          headers,
          body: JSON.stringify({
            userId: targetId,
            phone: targetId,
            title: form.title.trim(),
            body: form.body.trim(),
            notificationType: form.notificationType,
            imageUrl: form.imageUrl.trim(),
            actionUrl: form.actionUrl.trim(),
            screen: form.screen,
            isTest: true,
            allowDuplicate: true,
          }),
        });
        const data = await res.json();
        if (res.status === 401 || res.status === 403) {
          setAuthWarning(data.error || 'Admin authentication expired. Please re-login.');
        }
        if (res.ok && data.success) {
          setDispatchResult({
            type: 'success',
            msg: `Test push accepted by Firebase for ${data.customerName}! Message ID: ${data.messageId}. (${data.deliveryNote})`,
          });
          loadLogs();
        } else {
          setDispatchResult({
            type: 'error',
            msg: data.error || data.message || 'Test push could not be sent.',
          });
        }
      } catch (err) {
        setDispatchResult({ type: 'error', msg: err.message });
      } finally {
        setSendingTest(false);
      }
      return;
    }

    // Regular dispatch by audienceMode
    if (audienceMode === 'single') {
      if (!selectedCustomer) {
        setDispatchResult({ type: 'error', msg: 'Please search and select a customer recipient first.' });
        return;
      }
      setSending(true);
      setDispatchResult(null);
      try {
        const headers = await getAdminAuthHeaders();
        const res = await fetch(`${backendUrl}/api/notifications/send-to-user`, {
          method: 'POST',
          headers,
          body: JSON.stringify({
            userId: selectedCustomer.id,
            phone: selectedCustomer.mobile,
            title: form.title.trim(),
            body: form.body.trim(),
            notificationType: form.notificationType,
            imageUrl: form.imageUrl.trim(),
            actionUrl: form.actionUrl.trim(),
            screen: form.screen,
          }),
        });
        const data = await res.json();
        if (res.status === 401 || res.status === 403) {
          setAuthWarning(data.error || 'Admin authentication required.');
        }
        if (res.ok && data.success) {
          setDispatchResult({
            type: 'success',
            msg: `Notification accepted by FCM for ${data.customerName}! (Campaign: ${data.campaignId}). ${data.deliveryNote}`,
          });
          checkStatus();
          loadLogs();
        } else {
          setDispatchResult({
            type: 'error',
            msg: data.error || data.message || 'Failed to send notification to customer.',
          });
        }
      } catch (err) {
        setDispatchResult({ type: 'error', msg: err.message });
      } finally {
        setSending(false);
      }
      return;
    }

    if (audienceMode === 'multi') {
      if (selectedUserIds.length === 0) {
        setDispatchResult({ type: 'error', msg: 'Please select at least one customer.' });
        return;
      }
      setSending(true);
      setDispatchResult(null);
      try {
        const headers = await getAdminAuthHeaders();
        const res = await fetch(`${backendUrl}/api/notifications/send-to-users`, {
          method: 'POST',
          headers,
          body: JSON.stringify({
            userIds: selectedUserIds,
            title: form.title.trim(),
            body: form.body.trim(),
            notificationType: form.notificationType,
            imageUrl: form.imageUrl.trim(),
            actionUrl: form.actionUrl.trim(),
            screen: form.screen,
          }),
        });
        const data = await res.json();
        if (res.status === 401 || res.status === 403) {
          setAuthWarning(data.error || 'Admin authentication required.');
        }
        if (res.ok && data.success) {
          setDispatchResult({
            type: 'success',
            msg: `Multi-user push accepted by FCM for ${data.acceptedCount} device(s) (Intended: ${data.totalIntended}, Failed/No Token: ${data.failureCount}). ${data.deliveryNote}`,
          });
          checkStatus();
          loadLogs();
        } else {
          setDispatchResult({
            type: 'error',
            msg: data.error || data.message || 'Failed to dispatch notifications to selected customers.',
          });
        }
      } catch (err) {
        setDispatchResult({ type: 'error', msg: err.message });
      } finally {
        setSending(false);
      }
      return;
    }

    // Broadcast to All Customers
    if (
      !window.confirm(
        `Broadcast this notification to ${
          broadcastScope === 'recent_30d' ? 'active customers (30d)' : 'ALL eligible customer devices'
        } (~${estimatedBroadcastCount} registered devices)?`
      )
    ) {
      return;
    }

    setSending(true);
    setDispatchResult(null);
    try {
      const headers = await getAdminAuthHeaders();
      const res = await fetch(`${backendUrl}/api/notifications/broadcast`, {
        method: 'POST',
        headers,
        body: JSON.stringify({
          title: form.title.trim(),
          body: form.body.trim(),
          notificationType: form.notificationType,
          targetAudience: broadcastScope,
          imageUrl: form.imageUrl.trim(),
          actionUrl: form.actionUrl.trim(),
          screen: form.screen,
        }),
      });
      const data = await res.json();
      if (res.status === 401 || res.status === 403) {
        setAuthWarning(data.error || 'Admin authentication required.');
      }
      if (res.ok && data.success) {
        setDispatchResult({
          type: 'success',
          msg: `Broadcast accepted by FCM for ${data.acceptedCount}/${data.totalIntended} unique device(s) (Failed: ${data.failureCount}, Expired Tokens Cleaned: ${data.invalidTokensCleaned || 0}). ${data.deliveryNote}`,
        });
        checkStatus();
        loadLogs();
      } else {
        setDispatchResult({
          type: 'error',
          msg: data.error || data.message || 'Broadcast failed.',
        });
      }
    } catch (err) {
      setDispatchResult({ type: 'error', msg: err.message });
    } finally {
      setSending(false);
    }
  };

  const filteredLogs = useMemo(() => {
    const q = logSearch.trim().toLowerCase();
    return logs.filter((log) => {
      if (logTypeFilter !== 'all' && String(log.type || '').toLowerCase() !== logTypeFilter) {
        return false;
      }
      if (!q) return true;
      return (
        String(log.title || '').toLowerCase().includes(q) ||
        String(log.body || '').toLowerCase().includes(q) ||
        String(log.target_audience || '').toLowerCase().includes(q) ||
        String(log.user_id || '').toLowerCase().includes(q)
      );
    });
  }, [logs, logSearch, logTypeFilter]);

  const activeTypeMeta =
    NOTIFICATION_TYPES.find((t) => t.id === form.notificationType) || NOTIFICATION_TYPES[0];
  const activeScreenMeta =
    DEEP_LINK_SCREENS.find((s) => s.id === form.screen) || DEEP_LINK_SCREENS[0];

  return (
    <div>
      <PageHead
        title="Push Notifications Hub"
        subtitle="Manage individual, multi-user, and broadcast Firebase Cloud Messaging (FCM) notifications."
        actions={
          <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
            <span
              className={`badge ${serverStatus.firebaseReady ? 'badge-ok' : 'badge-warn'}`}
              style={{ fontSize: 12, padding: '6px 12px' }}
            >
              {serverStatus.loading
                ? 'Checking FCM...'
                : serverStatus.firebaseReady
                  ? `🔥 FCM Connected (${serverStatus.projectId})`
                  : '⚠️ FCM Disconnected'}
            </span>
            <button
              type="button"
              className="btn btn-secondary btn-sm"
              onClick={() => {
                checkStatus();
                fetchCustomers(customerSearch);
              }}
            >
              Refresh
            </button>
          </div>
        }
      />

      {authWarning && (
        <div
          className="sz-alert warn"
          style={{ marginBottom: 16, display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12, flexWrap: 'wrap' }}
        >
          <div>
            <strong>Authorization Required:</strong> {authWarning}
          </div>
          <button
            type="button"
            className="btn btn-primary btn-sm"
            onClick={() => {
              if (typeof onReauth === 'function') {
                onReauth();
              } else {
                clearOtpSession();
                supabase.auth.signOut().catch(() => {});
                window.location.reload();
              }
            }}
          >
            Sign Out & Re-Login
          </button>
        </div>
      )}

      {/* Top KPI Stats */}
      <div className="sz-stats" style={{ marginBottom: 20 }}>
        <Stat
          label="Eligible Devices (FCM)"
          value={serverStatus.registeredDevices}
          sub="Unique active tokens"
          tone="green"
        />
        <Stat
          label="Registered Customers"
          value={serverStatus.totalUsers || customers.length}
          sub="Supabase user profiles"
          tone="blue"
        />
        <Stat
          label="Firebase Engine"
          value={serverStatus.firebaseReady ? 'Active' : serverStatus.error ? 'Offline' : 'Pending'}
          sub={`Project: ${serverStatus.projectId || 'sabzee-wala'}`}
          tone={serverStatus.firebaseReady ? 'green' : 'amber'}
        />
        <Stat
          label="Campaigns Logged"
          value={logs.length}
          sub="Push & automated alerts"
          tone="purple"
        />
      </div>

      {/* Navigation Tabs */}
      <div style={{ display: 'flex', flexWrap: 'wrap', gap: 8, borderBottom: '2px solid var(--border)', marginBottom: 20, paddingBottom: 8 }}>
        <button
          type="button"
          className={`btn ${activeTab === 'composer' ? 'btn-primary' : 'btn-ghost'}`}
          onClick={() => setActiveTab('composer')}
        >
          ✉️ Compose & Send
        </button>
        <button
          type="button"
          className={`btn ${activeTab === 'orders' ? 'btn-primary' : 'btn-ghost'}`}
          onClick={() => setActiveTab('orders')}
        >
          🛵 Order Status Automation
        </button>
        <button
          type="button"
          className={`btn ${activeTab === 'logs' ? 'btn-primary' : 'btn-ghost'}`}
          onClick={() => {
            setActiveTab('logs');
            loadLogs();
          }}
        >
          📊 History & Delivery Reports ({logs.length})
        </button>
      </div>

      {/* TAB 1: UNIFIED NOTIFICATION COMPOSER & LIVE PREVIEW */}
      {activeTab === 'composer' && (
        <div
          style={{
            display: 'grid',
            gridTemplateColumns: 'minmax(340px, 1.3fr) minmax(290px, 0.75fr)',
            gap: 24,
            alignItems: 'start',
          }}
        >
          {/* Left Column: Audience + Composer Form */}
          <div style={{ display: 'flex', flexDirection: 'column', gap: 18 }}>
            {/* Step 1: Target Audience Card */}
            <div className="sz-card" style={{ padding: 20 }}>
              <h3 style={{ marginTop: 0, marginBottom: 12 }}>1. Target Audience</h3>
              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))', gap: 10, marginBottom: 16 }}>
                <button
                  type="button"
                  className={`btn ${audienceMode === 'single' ? 'btn-primary' : 'btn-secondary'}`}
                  style={{ justifyContent: 'center' }}
                  onClick={() => {
                    setAudienceMode('single');
                    setDispatchResult(null);
                  }}
                >
                  👤 Single Customer
                </button>
                <button
                  type="button"
                  className={`btn ${audienceMode === 'multi' ? 'btn-primary' : 'btn-secondary'}`}
                  style={{ justifyContent: 'center' }}
                  onClick={() => {
                    setAudienceMode('multi');
                    setDispatchResult(null);
                  }}
                >
                  👥 Multiple Customers ({selectedUserIds.length})
                </button>
                <button
                  type="button"
                  className={`btn ${audienceMode === 'broadcast' ? 'btn-primary' : 'btn-secondary'}`}
                  style={{ justifyContent: 'center' }}
                  onClick={() => {
                    setAudienceMode('broadcast');
                    setDispatchResult(null);
                  }}
                >
                  📣 Broadcast to All
                </button>
              </div>

              {/* Single or Multi Customer Picker */}
              {(audienceMode === 'single' || audienceMode === 'multi') && (
                <div>
                  <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginBottom: 10 }}>
                    <input
                      type="text"
                      placeholder="Search by customer name, mobile number, or user ID..."
                      value={customerSearch}
                      onChange={(e) => setCustomerSearch(e.target.value)}
                      style={{
                        flex: 1,
                        minWidth: 200,
                        padding: '8px 12px',
                        borderRadius: 8,
                        border: '1px solid var(--border)',
                        fontSize: 13,
                      }}
                    />
                    <select
                      value={tokenFilter}
                      onChange={(e) => setTokenFilter(e.target.value)}
                      style={{
                        padding: '8px 10px',
                        borderRadius: 8,
                        border: '1px solid var(--border)',
                        fontSize: 12,
                      }}
                    >
                      <option value="all">All Customers ({customers.length})</option>
                      <option value="ready">
                        FCM Ready Only ({customers.filter((c) => c.hasToken).length})
                      </option>
                    </select>
                    {audienceMode === 'multi' && (
                      <>
                        <button
                          type="button"
                          className="btn btn-secondary btn-sm"
                          onClick={selectAllVisibleEligible}
                        >
                          Select All Ready
                        </button>
                        {selectedUserIds.length > 0 && (
                          <button
                            type="button"
                            className="btn btn-ghost btn-sm"
                            onClick={() => setSelectedUserIds([])}
                          >
                            Clear ({selectedUserIds.length})
                          </button>
                        )}
                      </>
                    )}
                  </div>

                  {/* Customer List */}
                  <div
                    style={{
                      maxHeight: 240,
                      overflowY: 'auto',
                      border: '1px solid var(--border)',
                      borderRadius: 10,
                    }}
                  >
                    {loadingCustomers ? (
                      <div style={{ padding: 16, fontSize: 13, color: 'var(--text-muted)' }}>
                        Searching customers...
                      </div>
                    ) : filteredCustomers.length === 0 ? (
                      <div style={{ padding: 16, fontSize: 13, color: 'var(--text-muted)' }}>
                        No customers match your search.
                      </div>
                    ) : (
                      filteredCustomers.map((c) => {
                        const isSelectedSingle =
                          audienceMode === 'single' && String(selectedCustomer?.id) === String(c.id);
                        const isCheckedMulti =
                          audienceMode === 'multi' && selectedUserIds.includes(String(c.id));
                        return (
                          <div
                            key={c.id}
                            onClick={() => {
                              if (audienceMode === 'single') {
                                setSelectedCustomer(c);
                              } else {
                                toggleMultiUser(c.id);
                              }
                            }}
                            style={{
                              padding: '10px 12px',
                              borderBottom: '1px solid var(--border)',
                              cursor: 'pointer',
                              display: 'flex',
                              justifyContent: 'space-between',
                              alignItems: 'center',
                              gap: 10,
                              background: isSelectedSingle || isCheckedMulti ? '#E8F5E9' : 'transparent',
                            }}
                          >
                            <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                              {audienceMode === 'multi' && (
                                <input
                                  type="checkbox"
                                  checked={isCheckedMulti}
                                  onChange={() => {}}
                                  style={{ width: 16, height: 16, cursor: 'pointer' }}
                                />
                              )}
                              <div>
                                <div style={{ fontWeight: 700, fontSize: 13 }}>
                                  {c.full_name || 'Customer'}
                                </div>
                                <div style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                                  📱 {c.mobile || c.id} • ID: {c.id}
                                  {c.device_model ? ` • ${c.device_model}` : ''}
                                </div>
                              </div>
                            </div>
                            <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                              {c.hasToken ? (
                                <span className="badge badge-ok" style={{ fontSize: 10 }}>
                                  ● FCM Ready
                                </span>
                              ) : (
                                <span className="badge badge-warn" style={{ fontSize: 10 }}>
                                  No Token
                                </span>
                              )}
                            </div>
                          </div>
                        );
                      })
                    )}
                  </div>

                  {/* Selected Customer Details Card (Single Mode) */}
                  {audienceMode === 'single' && selectedCustomer && (
                    <div
                      style={{
                        marginTop: 12,
                        padding: 12,
                        borderRadius: 10,
                        background: selectedCustomer.hasToken ? '#F1F8E9' : '#FFF8E1',
                        border: `1px solid ${selectedCustomer.hasToken ? '#A5D6A7' : '#FFE082'}`,
                        display: 'flex',
                        justifyContent: 'space-between',
                        alignItems: 'center',
                        flexWrap: 'wrap',
                        gap: 8,
                      }}
                    >
                      <div>
                        <div style={{ fontWeight: 800, fontSize: 14 }}>
                          Selected: {selectedCustomer.full_name || 'Customer'}
                        </div>
                        <div style={{ fontSize: 12, color: 'var(--text-muted)' }}>
                          Mobile: <strong>{selectedCustomer.mobile || selectedCustomer.id}</strong> • User ID:{' '}
                          <strong>{selectedCustomer.id}</strong>
                          {selectedCustomer.fcmTokenPreview
                            ? ` • Device Token: ${selectedCustomer.fcmTokenPreview}`
                            : ' • No registered FCM token yet'}
                        </div>
                      </div>
                      <span className={`badge ${selectedCustomer.hasToken ? 'badge-ok' : 'badge-err'}`}>
                        {selectedCustomer.hasToken ? 'Deliverable via FCM' : 'Cannot Deliver (No Token)'}
                      </span>
                    </div>
                  )}

                  {/* Selected Multi Customers Chips */}
                  {audienceMode === 'multi' && selectedUsersList.length > 0 && (
                    <div
                      style={{
                        marginTop: 12,
                        padding: 12,
                        borderRadius: 10,
                        background: '#F8FAF9',
                        border: '1px solid var(--border)',
                      }}
                    >
                      <div style={{ fontSize: 12, fontWeight: 700, marginBottom: 8 }}>
                        Selected Recipients: {selectedUsersList.length} customer(s) —{' '}
                        <span style={{ color: '#2E7D32' }}>
                          {eligibleSelectedCount} with active FCM tokens
                        </span>
                      </div>
                      <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
                        {selectedUsersList.slice(0, 12).map((u) => (
                          <span
                            key={u.id}
                            className={`badge ${u.hasToken ? 'badge-ok' : 'badge-warn'}`}
                            style={{ cursor: 'pointer', fontSize: 11 }}
                            onClick={() => toggleMultiUser(u.id)}
                            title="Click to remove"
                          >
                            {u.full_name || u.mobile || u.id} ✕
                          </span>
                        ))}
                        {selectedUsersList.length > 12 && (
                          <span className="badge badge-info" style={{ fontSize: 11 }}>
                            +{selectedUsersList.length - 12} more
                          </span>
                        )}
                      </div>
                    </div>
                  )}
                </div>
              )}

              {/* Broadcast Audience Options */}
              {audienceMode === 'broadcast' && (
                <div
                  style={{
                    padding: 14,
                    borderRadius: 10,
                    background: '#F1F8E9',
                    border: '1px solid #C5E1A5',
                  }}
                >
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 10, marginBottom: 10 }}>
                    <div>
                      <div style={{ fontWeight: 800, fontSize: 14, color: '#1B5E20' }}>
                        Broadcast to Registered App Devices
                      </div>
                      <div style={{ fontSize: 12, color: '#33691E' }}>
                        Duplicate device tokens are automatically deduplicated and sent in 500-device FCM batches.
                      </div>
                    </div>
                    <div style={{ textAlign: 'right' }}>
                      <div style={{ fontSize: 11, fontWeight: 700, color: '#33691E' }}>ESTIMATED RECIPIENTS</div>
                      <div style={{ fontSize: 22, fontWeight: 900, color: '#1B5E20' }}>
                        {estimatedBroadcastCount}
                      </div>
                    </div>
                  </div>
                  <div style={{ display: 'flex', gap: 10, flexWrap: 'wrap' }}>
                    <label style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 13, cursor: 'pointer' }}>
                      <input
                        type="radio"
                        name="broadcastScope"
                        checked={broadcastScope === 'all'}
                        onChange={() => setBroadcastScope('all')}
                      />
                      All Eligible Customers ({serverStatus.registeredDevices})
                    </label>
                    <label style={{ display: 'flex', alignItems: 'center', gap: 6, fontSize: 13, cursor: 'pointer' }}>
                      <input
                        type="radio"
                        name="broadcastScope"
                        checked={broadcastScope === 'recent_30d'}
                        onChange={() => setBroadcastScope('recent_30d')}
                      />
                      Active in Last 30 Days (~{recent30dEligibleCount})
                    </label>
                  </div>
                </div>
              )}
            </div>

            {/* Step 2: Composer Card */}
            <div className="sz-card" style={{ padding: 20 }}>
              <h3 style={{ marginTop: 0, marginBottom: 12 }}>2. Notification Content</h3>

              {/* Quick Preset Templates */}
              <div style={{ marginBottom: 16 }}>
                <label
                  style={{
                    fontSize: 11,
                    fontWeight: 700,
                    color: 'var(--text-muted)',
                    display: 'block',
                    marginBottom: 8,
                    textTransform: 'uppercase',
                  }}
                >
                  Quick Offer Templates (Click to Fill)
                </label>
                <div style={{ display: 'flex', flexWrap: 'wrap', gap: 6 }}>
                  {QUICK_TEMPLATES.map((tpl, i) => (
                    <button
                      key={i}
                      type="button"
                      className="btn btn-secondary btn-sm"
                      style={{ fontSize: 12 }}
                      onClick={() =>
                        setForm((prev) => ({
                          ...prev,
                          notificationType: tpl.notificationType,
                          title: tpl.title,
                          body: tpl.body,
                          screen: tpl.screen,
                          actionUrl: tpl.actionUrl,
                        }))
                      }
                    >
                      {tpl.label}
                    </button>
                  ))}
                </div>
              </div>

              <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(220px, 1fr))', gap: 14, marginBottom: 14 }}>
                <div className="sz-field">
                  <label>Notification Type</label>
                  <select
                    value={form.notificationType}
                    onChange={(e) => setForm({ ...form, notificationType: e.target.value })}
                  >
                    {NOTIFICATION_TYPES.map((t) => (
                      <option key={t.id} value={t.id}>
                        {t.icon} {t.label}
                      </option>
                    ))}
                  </select>
                </div>

                <div className="sz-field">
                  <label>On Tap Open (Screen / Destination)</label>
                  <select
                    value={form.screen}
                    onChange={(e) => setForm({ ...form, screen: e.target.value })}
                  >
                    {DEEP_LINK_SCREENS.map((s) => (
                      <option key={s.id} value={s.id}>
                        {s.label}
                      </option>
                    ))}
                  </select>
                </div>
              </div>

              <div className="sz-field" style={{ marginBottom: 14 }}>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <label>Notification Title *</label>
                  <span style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                    {form.title.length}/120
                  </span>
                </div>
                <input
                  type="text"
                  maxLength={120}
                  required
                  placeholder="e.g. Fresh Mangoes & Veggies 20% Off! 🥭"
                  value={form.title}
                  onChange={(e) => setForm({ ...form, title: e.target.value })}
                />
              </div>

              <div className="sz-field" style={{ marginBottom: 14 }}>
                <div style={{ display: 'flex', justifyContent: 'space-between' }}>
                  <label>Notification Description / Message *</label>
                  <span style={{ fontSize: 11, color: 'var(--text-muted)' }}>
                    {form.body.length}/600
                  </span>
                </div>
                <textarea
                  rows={3}
                  maxLength={600}
                  required
                  placeholder="Write your clear, actionable notification message..."
                  value={form.body}
                  onChange={(e) => setForm({ ...form, body: e.target.value })}
                />
              </div>

              {/* Optional Image Upload + URL */}
              <div
                style={{
                  marginBottom: 14,
                  padding: 12,
                  borderRadius: 10,
                  background: '#FAFBF9',
                  border: '1px solid var(--border)',
                }}
              >
                <ImageUploader
                  folder="Notifications"
                  label="Rich Image (Optional — Uploaded to Supabase Storage or Image URL)"
                  value={form.imageUrl}
                  onChange={(url) => setForm({ ...form, imageUrl: url })}
                />
                <div style={{ fontSize: 11, color: 'var(--text-muted)', marginTop: 6 }}>
                  Tip: Public HTTPS images show as BigPicture cards on Android & iOS push drawers.
                </div>
              </div>

              {/* Optional Click Action / Deep Link */}
              <div className="sz-field" style={{ marginBottom: 16 }}>
                <label>Optional Action Link / Deep Link URL (Overrides default screen if provided)</label>
                <input
                  type="text"
                  placeholder="e.g. https://sabzeewala.app/offers or /orders or leave blank to use selected screen"
                  value={form.actionUrl}
                  onChange={(e) => setForm({ ...form, actionUrl: e.target.value })}
                />
              </div>

              {/* Optional Test Target Box when in Broadcast / Multi mode */}
              {(audienceMode === 'broadcast' || audienceMode === 'multi') && (
                <div className="sz-field" style={{ marginBottom: 14 }}>
                  <label>Test Notification Recipient (Mobile or User ID — for "Send Test" only)</label>
                  <input
                    type="text"
                    placeholder="Enter 10-digit mobile or User ID for safe single-device test..."
                    value={testTargetUserId}
                    onChange={(e) => setTestTargetUserId(e.target.value)}
                  />
                </div>
              )}

              {dispatchResult && (
                <div
                  className={`sz-alert ${dispatchResult.type === 'success' ? 'ok' : 'warn'}`}
                  style={{ marginBottom: 16 }}
                >
                  {dispatchResult.msg}
                </div>
              )}

              <div style={{ display: 'flex', gap: 12, flexWrap: 'wrap' }}>
                <button
                  type="button"
                  className="btn btn-secondary"
                  disabled={sending || sendingTest}
                  onClick={() => handleDispatch(true)}
                  style={{ height: 44 }}
                >
                  {sendingTest ? 'Sending Test...' : '🧪 Send Test Notification'}
                </button>
                <button
                  type="button"
                  className="btn btn-primary"
                  disabled={sending || sendingTest || !serverStatus.firebaseReady}
                  onClick={() => handleDispatch(false)}
                  style={{ flex: 1, minWidth: 200, justifyContent: 'center', height: 44, fontSize: 15 }}
                >
                  {sending
                    ? 'Dispatching via Firebase...'
                    : audienceMode === 'broadcast'
                      ? `🚀 Send Broadcast Now (${estimatedBroadcastCount} devices)`
                      : audienceMode === 'multi'
                        ? `🚀 Send to ${selectedUserIds.length} Selected Customer(s)`
                        : '🚀 Send to Customer Now'}
                </button>
              </div>
            </div>
          </div>

          {/* Right Column: Live Mobile Notification Preview */}
          <div style={{ position: 'sticky', top: 16 }}>
            <div className="sz-card" style={{ padding: 20, background: '#1A2421', color: '#fff' }}>
              <div
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'center',
                  marginBottom: 14,
                }}
              >
                <span style={{ fontSize: 11, fontWeight: 700, letterSpacing: 1, color: '#A5D6A7' }}>
                  LIVE DEVICE PREVIEW
                </span>
                <span
                  style={{
                    fontSize: 10,
                    padding: '3px 8px',
                    borderRadius: 99,
                    background: 'rgba(255,255,255,0.12)',
                    color: '#E8F5E9',
                  }}
                >
                  {activeTypeMeta.icon} {activeTypeMeta.label}
                </span>
              </div>

              {/* Smartphone Lock-Screen Notification Card */}
              <div
                style={{
                  background: '#ffffff',
                  borderRadius: 16,
                  padding: 14,
                  color: '#111827',
                  boxShadow: '0 10px 28px rgba(0,0,0,0.38)',
                }}
              >
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                    marginBottom: 8,
                  }}
                >
                  <div style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
                    <div
                      style={{
                        width: 20,
                        height: 20,
                        borderRadius: 6,
                        background: '#2E7D32',
                        color: '#fff',
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        fontSize: 11,
                        fontWeight: 800,
                      }}
                    >
                      S
                    </div>
                    <span style={{ fontSize: 11, fontWeight: 700, color: '#2E7D32' }}>SABZEEWALA</span>
                    <span style={{ fontSize: 11, color: '#9CA3AF' }}>• now</span>
                  </div>
                  <span style={{ fontSize: 10, color: '#6B7280', fontWeight: 600 }}>FCM</span>
                </div>

                <div style={{ fontWeight: 800, fontSize: 14, marginBottom: 4, lineHeight: 1.3 }}>
                  {form.title || 'Notification Title Preview'}
                </div>

                <div style={{ fontSize: 12, color: '#4B5563', lineHeight: 1.45, whiteSpace: 'pre-wrap' }}>
                  {form.body || 'Your notification message will appear here on Android and iOS devices.'}
                </div>

                {form.imageUrl && (
                  <div style={{ marginTop: 10 }}>
                    <img
                      src={form.imageUrl}
                      alt="Notification preview"
                      onError={(e) => {
                        e.currentTarget.style.display = 'none';
                      }}
                      style={{
                        width: '100%',
                        maxHeight: 150,
                        objectFit: 'cover',
                        borderRadius: 10,
                        border: '1px solid #E5E7EB',
                      }}
                    />
                  </div>
                )}

                <div
                  style={{
                    marginTop: 10,
                    paddingTop: 8,
                    borderTop: '1px solid #F3F4F6',
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'center',
                    fontSize: 11,
                    color: '#2E7D32',
                    fontWeight: 600,
                  }}
                >
                  <span>↗ Tap opens: {activeScreenMeta.label}</span>
                  {form.actionUrl && <span style={{ color: '#0277BD' }}>Custom Link</span>}
                </div>
              </div>

              {/* Audience Summary */}
              <div
                style={{
                  marginTop: 14,
                  padding: 12,
                  borderRadius: 10,
                  background: 'rgba(255,255,255,0.08)',
                  fontSize: 12,
                  lineHeight: 1.5,
                  color: '#D1FAE5',
                }}
              >
                <div>
                  <strong>Target:</strong>{' '}
                  {audienceMode === 'single'
                    ? selectedCustomer
                      ? `${selectedCustomer.full_name || 'Customer'} (${selectedCustomer.mobile || selectedCustomer.id})`
                      : 'No customer selected'
                    : audienceMode === 'multi'
                      ? `${selectedUserIds.length} customer(s) (${eligibleSelectedCount} FCM ready)`
                      : `${broadcastScope === 'recent_30d' ? 'Active Users (30d)' : 'All Eligible Devices'} (~${estimatedBroadcastCount})`}
                </div>
                {form.actionUrl && (
                  <div style={{ wordBreak: 'break-all', marginTop: 4 }}>
                    <strong>Action Link:</strong> {form.actionUrl}
                  </div>
                )}
                <div style={{ marginTop: 6, fontSize: 11, color: '#9CA3AF' }}>
                  Note: Firebase confirms FCM server acceptance; device rendering depends on the user having an active internet connection and notifications enabled.
                </div>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* TAB 2: STORE ORDER NOTIFICATION AUTOMATION */}
      {activeTab === 'orders' && (
        <div className="sz-card" style={{ padding: 24 }}>
          <h3 style={{ marginTop: 0, marginBottom: 8 }}>Automatic Store Order Notifications</h3>
          <p style={{ color: 'var(--text-muted)', fontSize: 13, marginBottom: 20 }}>
            Whenever order status changes in the <strong>Orders</strong> screen, an authenticated push notification is automatically dispatched to the customer via Firebase Cloud Messaging:
          </p>

          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(240px, 1fr))', gap: 16 }}>
            <div style={{ padding: 16, borderRadius: 10, background: '#E8F5E9', border: '1px solid #A5D6A7' }}>
              <div style={{ fontWeight: 800, color: '#2E7D32', marginBottom: 4 }}>🥕 1. Order Confirmed</div>
              <div style={{ fontSize: 13, color: '#1B5E20' }}>
                <em>"Your Sabzee order has been confirmed. Fresh veggies are being packed right now!"</em>
              </div>
            </div>

            <div style={{ padding: 16, borderRadius: 10, background: '#E1F5FE', border: '1px solid #81D4FA' }}>
              <div style={{ fontWeight: 800, color: '#0277BD', marginBottom: 4 }}>🛵 2. Out for Delivery</div>
              <div style={{ fontSize: 13, color: '#01579B' }}>
                <em>"Your order is on its way with [Rider Name]. Stay ready!"</em>
              </div>
            </div>

            <div style={{ padding: 16, borderRadius: 10, background: '#F1F8E9', border: '1px solid #C5E1A5' }}>
              <div style={{ fontWeight: 800, color: '#33691E', marginBottom: 4 }}>🥗 3. Order Delivered</div>
              <div style={{ fontSize: 13, color: '#1B5E20' }}>
                <em>"Your fresh items have been delivered safely. Thank you for shopping with SabzeeWala!"</em>
              </div>
            </div>

            <div style={{ padding: 16, borderRadius: 10, background: '#FFEBEE', border: '1px solid #EF9A9A' }}>
              <div style={{ fontWeight: 800, color: '#C62828', marginBottom: 4 }}>❌ 4. Order Cancelled</div>
              <div style={{ fontSize: 13, color: '#B71C1C' }}>
                <em>"Your order was cancelled. Refund processed to your wallet balance."</em>
              </div>
            </div>
          </div>
        </div>
      )}

      {/* TAB 3: CAMPAIGN HISTORY & DELIVERY REPORTS */}
      {activeTab === 'logs' && (
        <div className="sz-card" style={{ padding: 20 }}>
          <div
            style={{
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
              flexWrap: 'wrap',
              gap: 12,
              marginBottom: 14,
            }}
          >
            <div>
              <h3 style={{ margin: 0 }}>Notification History & FCM Delivery Reports</h3>
              <p style={{ margin: '4px 0 0', fontSize: 12, color: 'var(--text-muted)' }}>
                Counts below reflect <strong>FCM API Acceptance</strong> (Accepted vs Failed tokens). Actual screen display occurs when the device is online.
              </p>
            </div>
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
              <input
                type="text"
                placeholder="Search campaigns..."
                value={logSearch}
                onChange={(e) => setLogSearch(e.target.value)}
                style={{
                  padding: '6px 10px',
                  borderRadius: 8,
                  border: '1px solid var(--border)',
                  fontSize: 12,
                }}
              />
              <select
                value={logTypeFilter}
                onChange={(e) => setLogTypeFilter(e.target.value)}
                style={{
                  padding: '6px 10px',
                  borderRadius: 8,
                  border: '1px solid var(--border)',
                  fontSize: 12,
                }}
              >
                <option value="all">All Channels</option>
                <option value="broadcast">Broadcast</option>
                <option value="direct">Single Customer</option>
                <option value="selected_users">Multi-User</option>
                <option value="order_status">Order Automation</option>
                <option value="test">Test Pushes</option>
              </select>
              <button type="button" className="btn btn-secondary btn-sm" onClick={loadLogs}>
                Refresh
              </button>
            </div>
          </div>

          {loadingLogs ? (
            <p>Loading notification history...</p>
          ) : filteredLogs.length === 0 ? (
            <Empty text="No matching notification records found." />
          ) : (
            <div style={{ overflowX: 'auto' }}>
              <table className="sz-table" style={{ width: '100%' }}>
                <thead>
                  <tr>
                    <th>Notification</th>
                    <th>Content Type</th>
                    <th>Target Audience</th>
                    <th>FCM Acceptance</th>
                    <th>Status</th>
                    <th>Sent At</th>
                    <th>Actions</th>
                  </tr>
                </thead>
                <tbody>
                  {filteredLogs.map((log) => {
                    const accepted = log.accepted_count ?? log.recipients_count ?? 0;
                    const intended = log.intended_count ?? log.recipients_count ?? accepted;
                    const failed = log.failed_count ?? 0;
                    return (
                      <tr key={log.id}>
                        <td style={{ maxWidth: 260 }}>
                          <div style={{ fontWeight: 700, fontSize: 13 }}>{log.title}</div>
                          <div
                            style={{
                              fontSize: 12,
                              color: 'var(--text-muted)',
                              overflow: 'hidden',
                              textOverflow: 'ellipsis',
                              whiteSpace: 'nowrap',
                            }}
                          >
                            {log.body}
                          </div>
                          {(log.image_url || log.action_url) && (
                            <div style={{ display: 'flex', gap: 6, marginTop: 4 }}>
                              {log.image_url && (
                                <span className="badge badge-info" style={{ fontSize: 10 }}>
                                  🖼️ Image
                                </span>
                              )}
                              {log.action_url && (
                                <span className="badge badge-info" style={{ fontSize: 10 }}>
                                  🔗 Link
                                </span>
                              )}
                            </div>
                          )}
                        </td>
                        <td>
                          <span className="badge badge-info" style={{ fontSize: 11 }}>
                            {log.notification_type || log.type || 'standard'}
                          </span>
                        </td>
                        <td style={{ fontSize: 12 }}>
                          <div>{log.target_audience || (log.user_id ? `User: ${log.user_id}` : 'All Customers')}</div>
                          <div style={{ fontSize: 10, color: 'var(--text-muted)' }}>via {log.type}</div>
                        </td>
                        <td style={{ fontSize: 12 }}>
                          <strong>{accepted}</strong> / {intended} accepted
                          {failed > 0 && (
                            <div style={{ fontSize: 11, color: '#C62828' }}>{failed} failed</div>
                          )}
                        </td>
                        <td>
                          <span className={`badge ${statusBadgeClass(log.status)}`} style={{ fontSize: 11 }}>
                            {log.status || 'sent'}
                          </span>
                        </td>
                        <td style={{ fontSize: 12, color: 'var(--text-muted)', whiteSpace: 'nowrap' }}>
                          {new Date(log.created_at).toLocaleString()}
                        </td>
                        <td>
                          <button
                            type="button"
                            className="btn btn-ghost btn-sm"
                            onClick={() => setInspectLog(log)}
                          >
                            Details
                          </button>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
        </div>
      )}

      {/* Campaign Detail Inspector Modal */}
      {inspectLog && (
        <Modal open title="Campaign Details & Delivery Report" onClose={() => setInspectLog(null)} wide>
          <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            <div>
              <div style={{ fontSize: 11, fontWeight: 700, color: 'var(--text-muted)' }}>TITLE</div>
              <div style={{ fontSize: 16, fontWeight: 800 }}>{inspectLog.title}</div>
            </div>
            <div>
              <div style={{ fontSize: 11, fontWeight: 700, color: 'var(--text-muted)' }}>MESSAGE BODY</div>
              <div style={{ fontSize: 14, whiteSpace: 'pre-wrap' }}>{inspectLog.body}</div>
            </div>
            {inspectLog.image_url && (
              <div>
                <div style={{ fontSize: 11, fontWeight: 700, color: 'var(--text-muted)', marginBottom: 4 }}>
                  ATTACHED IMAGE
                </div>
                <img
                  src={inspectLog.image_url}
                  alt="Campaign"
                  style={{ maxHeight: 180, borderRadius: 10, border: '1px solid var(--border)' }}
                />
              </div>
            )}
            <div
              style={{
                display: 'grid',
                gridTemplateColumns: 'repeat(auto-fit, minmax(160px, 1fr))',
                gap: 10,
                padding: 12,
                borderRadius: 10,
                background: '#F8FAF9',
                border: '1px solid var(--border)',
                fontSize: 12,
              }}
            >
              <div>
                <strong>Audience:</strong> {inspectLog.target_audience || inspectLog.type}
              </div>
              <div>
                <strong>Content Type:</strong> {inspectLog.notification_type || 'standard'}
              </div>
              <div>
                <strong>Intended:</strong> {inspectLog.intended_count ?? inspectLog.recipients_count ?? 0}
              </div>
              <div>
                <strong>Accepted by FCM:</strong>{' '}
                {inspectLog.accepted_count ?? inspectLog.recipients_count ?? 0}
              </div>
              <div>
                <strong>Failed:</strong> {inspectLog.failed_count ?? 0}
              </div>
              <div>
                <strong>Status:</strong> {inspectLog.status}
              </div>
              <div>
                <strong>Screen:</strong> {inspectLog.screen || 'home'}
              </div>
              {inspectLog.sent_by && (
                <div>
                  <strong>Sent By:</strong> {inspectLog.sent_by}
                </div>
              )}
            </div>
            {inspectLog.action_url && (
              <div style={{ fontSize: 12, wordBreak: 'break-all' }}>
                <strong>Action Link:</strong> {inspectLog.action_url}
              </div>
            )}
            <div style={{ display: 'flex', justifyContent: 'flex-end', gap: 10, marginTop: 8 }}>
              <button
                type="button"
                className="btn btn-secondary"
                onClick={() => {
                  setForm({
                    title: inspectLog.title.replace(/^\[TEST\]\s*/i, ''),
                    body: inspectLog.body,
                    notificationType: inspectLog.notification_type || 'standard',
                    imageUrl: inspectLog.image_url || '',
                    screen: inspectLog.screen || 'home',
                    actionUrl: inspectLog.action_url || '',
                  });
                  setInspectLog(null);
                  setActiveTab('composer');
                }}
              >
                Load into Composer
              </button>
              <button type="button" className="btn btn-primary" onClick={() => setInspectLog(null)}>
                Done
              </button>
            </div>
          </div>
        </Modal>
      )}
    </div>
  );
}
