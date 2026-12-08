const express = require('express');
const cors = require('cors');
const axios = require('axios');
const jwt = require('jsonwebtoken');
const crypto = require('crypto');
const path = require('path');
const fs = require('fs');
const admin = require('firebase-admin');
const { initializeApp, getApps, getApp, cert } = require('firebase-admin/app');
const { getMessaging } = require('firebase-admin/messaging');
const { createClient } = require('@supabase/supabase-js');
require('dotenv').config();

const app = express();
app.set('trust proxy', 1);
app.use(cors());
app.use(
  express.json({
    verify: (req, _res, buf) => {
      // Preserve exact raw body bytes only for Cashfree webhook HMAC verification
      if (req.originalUrl && req.originalUrl.startsWith('/api/cashfree/webhook')) {
        req.rawBody = buf.toString('utf8');
      }
    },
  })
);

// Initialize Supabase Client
const SUPABASE_URL = process.env.SUPABASE_URL || 'https://mhqyaqvnlurqamojelae.supabase.co';
const SUPABASE_ANON_KEY =
  process.env.SUPABASE_SERVICE_ROLE_KEY ||
  process.env.SUPABASE_ANON_KEY ||
  '';
const supabase = createClient(SUPABASE_URL, SUPABASE_ANON_KEY);

// Initialize Firebase Admin SDK (v14 modular API) once and preserve existing connection
let firebaseAdmin = null;
let firebaseProjectId = null;
const serviceAccountPath = path.join(__dirname, 'serviceAccountKey.json');
let serviceAccount = null;

if (process.env.FIREBASE_SERVICE_ACCOUNT) {
  try {
    serviceAccount = JSON.parse(process.env.FIREBASE_SERVICE_ACCOUNT);
  } catch (err) {
    try {
      const decoded = Buffer.from(process.env.FIREBASE_SERVICE_ACCOUNT, 'base64').toString('utf8');
      serviceAccount = JSON.parse(decoded);
    } catch (_bErr) {
      console.error('[FCM] Failed to parse FIREBASE_SERVICE_ACCOUNT env var:', err.message);
    }
  }
} else if (fs.existsSync(serviceAccountPath)) {
  try {
    serviceAccount = require(serviceAccountPath);
  } catch (err) {
    console.error('[FCM] Failed to load serviceAccountKey.json:', err.message);
  }
}

if (serviceAccount) {
  try {
    const existingApps = getApps();
    firebaseAdmin = existingApps.length > 0
      ? getApp()
      : initializeApp({
          credential: cert(serviceAccount),
        });
    firebaseProjectId = serviceAccount.project_id || firebaseAdmin.options?.projectId || 'sabzee-wala';
    console.log(`[FCM] Firebase Admin initialized once for project: ${firebaseProjectId}`);
  } catch (err) {
    console.error('[FCM] Firebase Admin initialization error:', err.message);
  }
} else {
  console.warn('[FCM] serviceAccountKey.json or FIREBASE_SERVICE_ACCOUNT not found. Push notifications will be unavailable.');
}

function getFcmMessaging() {
  if (!firebaseAdmin) return null;
  return getMessaging(firebaseAdmin);
}

const PORT = process.env.PORT || 5000;
const JWT_SECRET = process.env.JWT_SECRET || 'sabzee_super_secret_key_12345';

// Same credentials as Flutter: lib/screens/login_screen.dart
const MSG91_WIDGET_ID = process.env.MSG91_WIDGET_ID;
const MSG91_WIDGET_AUTH_KEY =
  process.env.MSG91_WIDGET_AUTH_KEY || process.env.MSG91_AUTH_KEY;

const WIDGET_BASE = 'https://control.msg91.com/api/v5/widget';

function normalizePhone(phone) {
  const digits = String(phone || '').replace(/\D/g, '');
  if (digits.length === 10) return `91${digits}`;
  return digits;
}

async function issueSession(phone) {
  const digits = normalizePhone(phone);
  const last10 = digits.slice(-10);
  const sessionUser = { phone: digits, role: 'customer' };

  // Emergency master admins fallback
  const masterPhones = ['9876543210', '9718805484', '7050057572', '9599989241'];
  if (last10.length === 10 && (masterPhones.includes(last10) || masterPhones.includes(digits))) {
    sessionUser.role = 'admin';
  } else if (last10.length === 10) {
    // Dynamic check in Supabase admin_users table
    try {
      const { data: adminRow } = await supabase
        .from('admin_users')
        .select('role, status')
        .ilike('mobile', `%${last10}%`)
        .eq('status', 'active')
        .maybeSingle();

      if (adminRow) {
        sessionUser.role = adminRow.role || 'admin';
      }
    } catch (e) {
      console.warn('Backend admin_users check error:', e.message);
    }
  }

  const token = jwt.sign(sessionUser, JWT_SECRET, { expiresIn: '30d' });
  return { token, user: sessionUser };
}

function extractReqId(payload) {
  if (!payload) return null;
  if (typeof payload === 'string') {
    if (/authenticationfailure|error|fail/i.test(payload)) return null;
    return payload;
  }
  const candidate =
    payload.reqId ||
    payload.requestID ||
    payload.requestId ||
    (payload.type === 'success' ? payload.message : null) ||
    null;
  if (candidate && /authenticationfailure|error|fail/i.test(String(candidate))) {
    return null;
  }
  return candidate;
}

function isMsg91Success(data) {
  if (!data) return false;
  const type = String(data.type || data.status || '').toLowerCase();
  const message = String(data.message || '').toLowerCase();
  if (message.includes('authenticationfailure') || type === 'error') return false;
  return (
    type === 'success' ||
    message.includes('otp verified') ||
    message.includes('verified successfully')
  );
}

function widgetPayload(extra = {}) {
  return {
    widgetId: MSG91_WIDGET_ID,
    tokenAuth: MSG91_WIDGET_AUTH_KEY,
    ...extra,
  };
}

function ensureWidgetConfig(res) {
  if (!MSG91_WIDGET_ID || !MSG91_WIDGET_AUTH_KEY) {
    res.status(500).json({
      error:
        'MSG91 widget is not configured. Set MSG91_WIDGET_ID and MSG91_WIDGET_AUTH_KEY in backend/.env',
    });
    return false;
  }
  return true;
}

// -------------------------------------------------------------
// OTP — same MSG91 Widget HTTP API used by @msg91comm/sendotp-sdk
// POST /sendOtpMobile  body: { widgetId, tokenAuth, identifier }
// POST /verifyOtp      body: { widgetId, tokenAuth, reqId, otp }
// -------------------------------------------------------------

app.post('/api/auth/send-otp', async (req, res) => {
  if (!ensureWidgetConfig(res)) return;

  const phone = normalizePhone(req.body.phone);
  if (!phone) {
    return res.status(400).json({ error: 'Phone number is required' });
  }

  try {
    const response = await axios.post(
      `${WIDGET_BASE}/sendOtpMobile`,
      widgetPayload({ identifier: phone }),
      {
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
      }
    );

    const data = response.data || {};
    const reqId = extractReqId(data);

    console.log('MSG91 sendOtpMobile response:', JSON.stringify(data));

    if (reqId || isMsg91Success(data)) {
      return res.json({
        success: true,
        message: 'OTP sent successfully via MSG91 Widget.',
        reqId: reqId || data.message || null,
        raw: data,
      });
    }

    return res.status(400).json({
      error: data.message || data.error || 'Failed to send OTP via MSG91.',
      details: data,
    });
  } catch (error) {
    console.error('MSG91 Send Error:', error.response?.data || error.message);
    return res.status(500).json({
      error:
        error.response?.data?.message ||
        error.response?.data?.error ||
        'Internal server error during SMS dispatch.',
      details: error.response?.data || null,
    });
  }
});

app.post('/api/auth/verify-otp', async (req, res) => {
  if (!ensureWidgetConfig(res)) return;

  const phone = normalizePhone(req.body.phone);
  const { otp, reqId } = req.body;

  if (!phone || !otp) {
    return res.status(400).json({ error: 'Phone number and OTP code are required.' });
  }
  if (!reqId) {
    return res.status(400).json({
      error: 'Missing reqId. Please request a new OTP.',
    });
  }

  try {
    const response = await axios.post(
      `${WIDGET_BASE}/verifyOtp`,
      widgetPayload({ reqId, otp: String(otp) }),
      {
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
      }
    );

    const data = response.data || {};
    console.log('MSG91 verifyOtp response:', JSON.stringify(data));

    if (isMsg91Success(data) || Boolean(data['access-token'] || data.access_token)) {
      const session = await issueSession(phone);
      return res.json({
        success: true,
        message: 'OTP Verified successfully.',
        accessToken: data.message || data['access-token'] || data.access_token || null,
        ...session,
      });
    }

    return res.status(400).json({
      error: data.message || data.error || 'OTP Verification failed.',
      details: data,
    });
  } catch (error) {
    console.error('MSG91 Verify Error:', error.response?.data || error.message);
    return res.status(500).json({
      error:
        error.response?.data?.message ||
        error.response?.data?.error ||
        'Internal server error during OTP verification.',
      details: error.response?.data || null,
    });
  }
});

app.post('/api/auth/verify-widget-token', async (req, res) => {
  const { accessToken } = req.body;
  if (!accessToken) {
    return res.status(400).json({ error: 'Access token from client widget is required.' });
  }
  if (!ensureWidgetConfig(res)) return;

  try {
    const response = await axios.post(
      `${WIDGET_BASE}/verifyAccessToken`,
      {
        authkey: MSG91_WIDGET_AUTH_KEY,
        'access-token': accessToken,
      },
      {
        headers: {
          'Content-Type': 'application/json',
          Accept: 'application/json',
        },
      }
    );

    if (
      response.data &&
      (response.data.type === 'success' ||
        response.data.status === 'success' ||
        response.data.mobile)
    ) {
      const phone = response.data.mobile || response.data?.data?.mobile || response.data?.identifier || '';
      if (!phone || normalizePhone(phone).length < 10) {
        return res.status(400).json({
          error: 'Verified phone number missing from widget response.',
        });
      }
      const session = await issueSession(phone);
      return res.json({
        success: true,
        message: 'Access Token verified successfully.',
        ...session,
      });
    }

    return res.status(400).json({
      error: response.data?.message || 'Access token verification failed on MSG91.',
    });
  } catch (error) {
    console.error('MSG91 Widget Verify Error:', error.response?.data || error.message);
    return res.status(500).json({
      error: 'Internal server error during Widget verification.',
    });
  }
});

const verifyToken = (req, res, next) => {
  const authHeader = req.headers['authorization'];
  if (!authHeader) {
    return res.status(401).json({ error: 'Access Denied: No Authorization header provided.' });
  }
  const token = authHeader.split(' ')[1];
  if (!token) {
    return res.status(401).json({ error: 'Access Denied: Token format is invalid.' });
  }
  try {
    req.user = jwt.verify(token, JWT_SECRET);
    next();
  } catch {
    return res.status(403).json({ error: 'Access Denied: Session Token is invalid or expired.' });
  }
};

// ============================================================================
// FIREBASE CLOUD MESSAGING (FCM) NOTIFICATION HELPERS, SECURITY & ENDPOINTS
// ============================================================================

const MASTER_ADMIN_PHONES = ['9876543210', '9718805484', '7050057572', '9599989241'];
const MASTER_ADMIN_EMAILS = ['syedafsehehsani@gmail.com', 'saehsani.dev@gmail.com', 'sabzeewala@gmail.com'];
const FCM_MULTICAST_BATCH_SIZE = 500;
const notifRateBuckets = new Map();
const recentCampaignFingerprints = new Map();

async function resolveActiveAdmin({ phone, email }) {
  const digits = String(phone || '').replace(/\D/g, '');
  const last10 = digits.length >= 10 ? digits.slice(-10) : digits;
  const normEmail = String(email || '').trim().toLowerCase();

  if (last10.length === 10 && (MASTER_ADMIN_PHONES.includes(last10) || MASTER_ADMIN_PHONES.includes(digits))) {
    return { id: last10, role: 'super_admin', identifier: last10 };
  }
  if (normEmail && MASTER_ADMIN_EMAILS.includes(normEmail)) {
    return { id: normEmail, role: 'super_admin', identifier: normEmail };
  }

  try {
    if (last10.length === 10) {
      const { data: byPhone } = await supabase
        .from('admin_users')
        .select('id, name, role, status, mobile, email')
        .ilike('mobile', `%${last10}%`)
        .eq('status', 'active')
        .limit(1);
      if (Array.isArray(byPhone) && byPhone.length > 0) {
        return { ...byPhone[0], identifier: byPhone[0].mobile || last10 };
      }
    }
    if (normEmail) {
      const { data: byEmail } = await supabase
        .from('admin_users')
        .select('id, name, role, status, mobile, email')
        .ilike('email', normEmail)
        .eq('status', 'active')
        .limit(1);
      if (Array.isArray(byEmail) && byEmail.length > 0) {
        return { ...byEmail[0], identifier: byEmail[0].email || normEmail };
      }
    }
  } catch (err) {
    console.warn('[Admin Auth] admin_users lookup warning:', err.message);
  }
  return null;
}

async function verifyAdminRequest(req, res, next) {
  const authHeader = req.headers['authorization'] || '';
  const token = authHeader.startsWith('Bearer ') ? authHeader.slice(7).trim() : '';
  if (!token) {
    return res.status(401).json({ error: 'Unauthorized: Admin authentication token required.' });
  }

  // 1. Check backend-signed OTP/Admin JWT
  try {
    const decoded = jwt.verify(token, JWT_SECRET);
    const adminRow = await resolveActiveAdmin({ phone: decoded.phone, email: decoded.email });
    if (adminRow && String(decoded.role || '').toLowerCase() !== 'customer') {
      req.adminUser = adminRow;
      return next();
    }
    if (decoded && String(decoded.role || '').toLowerCase() === 'customer') {
      return res.status(403).json({ error: 'Forbidden: Customer tokens cannot send admin notifications.' });
    }
  } catch (_) {
    // Token might be a Supabase Auth JWT — verify below
  }

  // 2. Check Supabase Auth JWT (for email/password admin sign-ins)
  try {
    const { data, error } = await supabase.auth.getUser(token);
    if (!error && data?.user) {
      const adminRow = await resolveActiveAdmin({
        email: data.user.email,
        phone: data.user.phone,
      });
      if (adminRow) {
        req.adminUser = adminRow;
        return next();
      }
      return res.status(403).json({ error: 'Forbidden: Account does not have active admin permissions.' });
    }
  } catch (_) {}

  return res.status(401).json({ error: 'Unauthorized: Invalid or expired admin session.' });
}

function notificationRateLimiter(req, res, next) {
  const key = req.adminUser?.identifier || req.ip || 'anon';
  const now = Date.now();
  const windowMs = 60 * 1000;
  const maxRequests = 25;

  const history = (notifRateBuckets.get(key) || []).filter((ts) => now - ts < windowMs);
  if (history.length >= maxRequests) {
    return res.status(429).json({
      error: 'Rate limit exceeded for notifications. Please wait a minute before sending more.',
    });
  }
  history.push(now);
  notifRateBuckets.set(key, history);
  return next();
}

function checkDuplicateCampaign(fingerprint, { isTest = false, allowDuplicate = false } = {}) {
  if (isTest || allowDuplicate) return false;
  const now = Date.now();
  const cooldownMs = 30 * 1000;
  for (const [k, ts] of recentCampaignFingerprints.entries()) {
    if (now - ts > cooldownMs) recentCampaignFingerprints.delete(k);
  }
  const prev = recentCampaignFingerprints.get(fingerprint);
  if (prev && now - prev < cooldownMs) {
    return true;
  }
  recentCampaignFingerprints.set(fingerprint, now);
  return false;
}

function isValidHttpUrl(val) {
  try {
    const u = new URL(String(val));
    return u.protocol === 'https:' || u.protocol === 'http:';
  } catch {
    return false;
  }
}

function validateNotificationInput(payload = {}) {
  const title = String(payload.title || '').trim();
  const body = String(payload.body || '').trim();
  const notificationType = String(payload.notificationType || payload.type || 'standard').trim() || 'standard';
  const imageUrl = payload.imageUrl ? String(payload.imageUrl).trim() : '';
  const actionUrl = payload.actionUrl ? String(payload.actionUrl).trim() : '';
  const screen = String(payload.screen || 'home').trim() || 'home';

  if (!title || !body) {
    return { valid: false, error: 'Notification title and message body are required.' };
  }
  if (title.length > 150) {
    return { valid: false, error: 'Notification title must be 150 characters or fewer.' };
  }
  if (body.length > 1000) {
    return { valid: false, error: 'Notification message body must be 1000 characters or fewer.' };
  }
  if (imageUrl && !isValidHttpUrl(imageUrl)) {
    return { valid: false, error: 'Notification image URL must start with http:// or https://.' };
  }
  if (actionUrl && !isValidHttpUrl(actionUrl) && !actionUrl.startsWith('/')) {
    return { valid: false, error: 'Action link must be a valid URL (https://...) or app route (/...).' };
  }

  return {
    valid: true,
    clean: { title, body, notificationType, imageUrl, actionUrl, screen },
  };
}

function stringifyFcmData(obj = {}) {
  const out = {};
  for (const [k, v] of Object.entries(obj)) {
    if (v !== undefined && v !== null) {
      out[String(k)] = String(v);
    }
  }
  return out;
}

function buildFcmMessageParts({ title, body, notificationType, imageUrl, actionUrl, screen, campaignId, data = {} }) {
  const cleanData = stringifyFcmData({
    screen: screen || 'home',
    notification_type: notificationType || 'standard',
    click_action: 'FLUTTER_NOTIFICATION_CLICK',
    ...(imageUrl ? { image_url: imageUrl } : {}),
    ...(actionUrl ? { action_url: actionUrl } : {}),
    ...(campaignId ? { campaign_id: campaignId } : {}),
    ...data,
  });

  const androidNotification = {
    channelId: 'sabzee_orders_channel',
    sound: 'default',
    priority: 'max',
    ...(imageUrl ? { imageUrl } : {}),
  };

  const apnsConfig = {
    payload: {
      aps: {
        sound: 'default',
        ...(imageUrl ? { 'mutable-content': 1 } : {}),
      },
    },
    ...(imageUrl ? { fcmOptions: { imageUrl } } : {}),
  };

  const webpushConfig = {
    notification: {
      title,
      body,
      ...(imageUrl ? { image: imageUrl } : {}),
    },
    ...(actionUrl && isValidHttpUrl(actionUrl) ? { fcmOptions: { link: actionUrl } } : {}),
  };

  return {
    notification: {
      title,
      body,
      ...(imageUrl ? { imageUrl } : {}),
    },
    data: cleanData,
    android: {
      priority: 'high',
      notification: androidNotification,
    },
    apns: apnsConfig,
    webpush: webpushConfig,
  };
}

function isInvalidFcmTokenError(err) {
  const code = String(err?.code || err?.errorInfo?.code || '').toLowerCase();
  const msg = String(err?.message || '').toLowerCase();
  return (
    code.includes('registration-token-not-registered') ||
    code.includes('invalid-registration-token') ||
    code.includes('mismatched-credential') ||
    msg.includes('requested entity was not found') ||
    msg.includes('not a valid fcm registration token')
  );
}

async function cleanInvalidFcmTokens(tokens = []) {
  const uniqueInvalid = [...new Set(tokens.filter((t) => typeof t === 'string' && t.trim().length > 0))];
  if (!uniqueInvalid.length) return 0;
  try {
    const { data, error } = await supabase
      .from('users')
      .update({ fcm_token: null })
      .in('fcm_token', uniqueInvalid)
      .select('id');
    if (error) {
      console.warn('[FCM Cleanup] Failed clearing stale tokens:', error.message);
      return 0;
    }
    const clearedCount = Array.isArray(data) ? data.length : 0;
    if (clearedCount > 0) {
      console.log(`[FCM Cleanup] Removed ${clearedCount} expired/invalid device token(s) from users table.`);
    }
    return clearedCount;
  } catch (err) {
    console.warn('[FCM Cleanup] Exception:', err.message);
    return 0;
  }
}

async function dispatchFcmMulticastBatches({ messaging, tokens, messageParts }) {
  const uniqueTokens = [...new Set((tokens || []).map((t) => String(t || '').trim()).filter((t) => t.length > 10))];
  let successCount = 0;
  let failureCount = 0;
  const invalidTokens = [];
  const failureSamples = [];

  for (let i = 0; i < uniqueTokens.length; i += FCM_MULTICAST_BATCH_SIZE) {
    const batch = uniqueTokens.slice(i, i + FCM_MULTICAST_BATCH_SIZE);
    const response = await messaging.sendEachForMulticast({
      tokens: batch,
      ...messageParts,
    });

    successCount += response.successCount || 0;
    failureCount += response.failureCount || 0;

    if (Array.isArray(response.responses)) {
      response.responses.forEach((resp, idx) => {
        if (!resp.success && resp.error) {
          if (isInvalidFcmTokenError(resp.error)) {
            invalidTokens.push(batch[idx]);
          }
          if (failureSamples.length < 5) {
            failureSamples.push({
              code: resp.error.code || 'unknown',
              message: resp.error.message || 'Send failed',
            });
          }
        }
      });
    }
  }

  const invalidTokensCleaned = await cleanInvalidFcmTokens(invalidTokens);

  return {
    uniqueDeviceCount: uniqueTokens.length,
    successCount,
    failureCount,
    invalidTokensCleaned,
    failureSamples,
  };
}

async function recordNotificationHistory({
  title,
  body,
  type,
  notificationType,
  targetAudience,
  userId,
  imageUrl,
  actionUrl,
  screen,
  intendedCount,
  acceptedCount,
  failedCount,
  status,
  sentBy,
  campaignMeta,
}) {
  const extendedPayload = {
    title,
    body,
    type: type || 'broadcast',
    user_id: userId || null,
    status: status || 'sent',
    recipients_count: acceptedCount ?? intendedCount ?? 0,
    notification_type: notificationType || 'standard',
    target_audience: targetAudience || type || 'all',
    image_url: imageUrl || null,
    action_url: actionUrl || null,
    screen: screen || 'home',
    intended_count: intendedCount ?? 0,
    accepted_count: acceptedCount ?? 0,
    failed_count: failedCount ?? 0,
    sent_by: sentBy || null,
    campaign_meta: campaignMeta || {},
  };

  try {
    const { data, error } = await supabase
      .from('notifications')
      .insert(extendedPayload)
      .select()
      .maybeSingle();

    if (!error) return data;

    // Fallback gracefully if Supabase notifications table has base columns only
    const basePayload = {
      title,
      body,
      type: type || 'broadcast',
      user_id: userId || null,
      status: status || `${acceptedCount ?? 0} accepted / ${failedCount ?? 0} failed`,
      recipients_count: acceptedCount ?? intendedCount ?? 0,
    };
    const { data: fallbackData } = await supabase
      .from('notifications')
      .insert(basePayload)
      .select()
      .maybeSingle();
    return fallbackData;
  } catch (err) {
    console.warn('[Notification History] Log warning:', err.message);
    return null;
  }
}

// 1. Get FCM Status and registered device count
app.get('/api/notifications/status', async (_req, res) => {
  try {
    const [{ count, error }, { count: totalUsers }] = await Promise.all([
      supabase.from('users').select('id', { count: 'exact', head: true }).not('fcm_token', 'is', null),
      supabase.from('users').select('id', { count: 'exact', head: true }),
    ]);

    return res.json({
      ok: true,
      firebaseReady: Boolean(getFcmMessaging()),
      projectId: firebaseProjectId || (firebaseAdmin ? 'sabzee-wala' : null),
      registeredDeviceCount: count || 0,
      totalUsersCount: totalUsers || 0,
      supabaseError: error ? error.message : null,
    });
  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});

// 1b. Search customers and inspect FCM token availability (Admin only)
app.get('/api/notifications/recipients', verifyAdminRequest, async (req, res) => {
  try {
    const q = String(req.query.q || '').trim();
    let query = supabase
      .from('users')
      .select('id, full_name, mobile, email, fcm_token, last_active_time, device_model, android_version')
      .order('last_active_time', { ascending: false, nullsFirst: false })
      .limit(150);

    if (q) {
      const safe = q.replace(/[,()]/g, '');
      query = query.or(`full_name.ilike.%${safe}%,mobile.ilike.%${safe}%,id.ilike.%${safe}%`);
    }

    const { data, error } = await query;
    if (error) throw error;

    const customers = (data || []).map((u) => ({
      id: u.id,
      full_name: u.full_name,
      mobile: u.mobile,
      email: u.email,
      hasToken: typeof u.fcm_token === 'string' && u.fcm_token.trim().length > 10,
      fcmTokenPreview: u.fcm_token ? `...${String(u.fcm_token).slice(-8)}` : null,
      last_active_time: u.last_active_time,
      device_model: u.device_model,
    }));

    return res.json({ success: true, customers });
  } catch (err) {
    return res.status(500).json({ error: err.message || 'Failed to fetch notification recipients.' });
  }
});

// 1c. Notification campaign history & delivery reports (Admin only)
app.get('/api/notifications/history', verifyAdminRequest, async (_req, res) => {
  try {
    const { data, error } = await supabase
      .from('notifications')
      .select('*')
      .order('created_at', { ascending: false })
      .limit(100);

    if (error) throw error;
    return res.json({ success: true, logs: data || [] });
  } catch (err) {
    return res.status(500).json({ error: err.message || 'Failed to load notification history.' });
  }
});

// 2. Broadcast push notification to ALL registered eligible customer devices (batched 500/req)
app.post('/api/notifications/broadcast', verifyAdminRequest, notificationRateLimiter, async (req, res) => {
  const messaging = getFcmMessaging();
  if (!messaging) {
    return res.status(500).json({ error: 'Firebase Admin Messaging is not configured. Check serviceAccountKey.json.' });
  }

  const validated = validateNotificationInput(req.body);
  if (!validated.valid) {
    return res.status(400).json({ error: validated.error });
  }

  const { title, body, notificationType, imageUrl, actionUrl, screen } = validated.clean;
  const isTest = Boolean(req.body.isTest);
  const allowDuplicate = Boolean(req.body.allowDuplicate);
  const targetAudience = String(req.body.targetAudience || 'all');

  const dupKey = `broadcast:${targetAudience}:${title}:${body}:${imageUrl}:${actionUrl}`;
  if (checkDuplicateCampaign(dupKey, { isTest, allowDuplicate })) {
    return res.status(409).json({
      error: 'Duplicate broadcast prevented: this exact campaign was already sent within the last 30 seconds.',
    });
  }

  try {
    let query = supabase
      .from('users')
      .select('id, fcm_token, last_active_time')
      .not('fcm_token', 'is', null);

    if (targetAudience === 'recent_30d') {
      const since = new Date(Date.now() - 30 * 24 * 60 * 60 * 1000).toISOString();
      query = query.gte('last_active_time', since);
    }

    const { data: users, error } = await query;
    if (error) throw error;

    const tokens = (users || [])
      .map((u) => u.fcm_token)
      .filter((t) => typeof t === 'string' && t.trim().length > 10);

    if (tokens.length === 0) {
      return res.status(404).json({
        success: false,
        message: 'No registered customer devices found with active FCM tokens.',
      });
    }

    const campaignId = `CMP_${Date.now()}`;
    const messageParts = buildFcmMessageParts({
      title,
      body,
      notificationType,
      imageUrl,
      actionUrl,
      screen,
      campaignId,
      data: req.body.data,
    });

    const stats = await dispatchFcmMulticastBatches({
      messaging,
      tokens,
      messageParts,
    });

    console.log(
      `[FCM Broadcast] Accepted: ${stats.successCount}/${stats.uniqueDeviceCount}, Failed: ${stats.failureCount}, Cleaned: ${stats.invalidTokensCleaned}`
    );

    const statusLabel = stats.failureCount === 0
      ? 'accepted'
      : stats.successCount > 0
        ? 'partial'
        : 'failed';

    await recordNotificationHistory({
      title,
      body,
      type: 'broadcast',
      notificationType,
      targetAudience: targetAudience === 'recent_30d' ? 'Active Users (30d)' : 'All Customers',
      imageUrl,
      actionUrl,
      screen,
      intendedCount: stats.uniqueDeviceCount,
      acceptedCount: stats.successCount,
      failedCount: stats.failureCount,
      status: statusLabel,
      sentBy: req.adminUser?.identifier,
      campaignMeta: {
        campaignId,
        rawTokenRows: tokens.length,
        deduplicatedDevices: stats.uniqueDeviceCount,
        invalidTokensCleaned: stats.invalidTokensCleaned,
        failureSamples: stats.failureSamples,
      },
    });

    return res.json({
      success: stats.successCount > 0,
      campaignId,
      totalIntended: stats.uniqueDeviceCount,
      totalTargeted: stats.uniqueDeviceCount,
      successCount: stats.successCount,
      acceptedCount: stats.successCount,
      failureCount: stats.failureCount,
      invalidTokensCleaned: stats.invalidTokensCleaned,
      status: statusLabel,
      deliveryNote: 'Firebase confirms acceptance by FCM servers; final device display depends on device connectivity.',
      failureSamples: stats.failureSamples,
    });
  } catch (err) {
    console.error('[FCM Broadcast Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to dispatch broadcast notification.' });
  }
});

// 2b. Send push notification to MULTIPLE selected customers (deduplicated + 500-token batching)
app.post('/api/notifications/send-to-users', verifyAdminRequest, notificationRateLimiter, async (req, res) => {
  const messaging = getFcmMessaging();
  if (!messaging) {
    return res.status(500).json({ error: 'Firebase Admin Messaging is not configured. Check serviceAccountKey.json.' });
  }

  const userIds = Array.isArray(req.body.userIds) ? req.body.userIds.filter(Boolean) : [];
  if (userIds.length === 0) {
    return res.status(400).json({ error: 'Please select at least one customer recipient.' });
  }

  const validated = validateNotificationInput(req.body);
  if (!validated.valid) {
    return res.status(400).json({ error: validated.error });
  }

  const { title, body, notificationType, imageUrl, actionUrl, screen } = validated.clean;
  const isTest = Boolean(req.body.isTest);
  const allowDuplicate = Boolean(req.body.allowDuplicate);

  const dupKey = `multi:${userIds.slice().sort().join(',')}:${title}:${body}:${imageUrl}:${actionUrl}`;
  if (checkDuplicateCampaign(dupKey, { isTest, allowDuplicate })) {
    return res.status(409).json({
      error: 'Duplicate notification prevented: identical message sent to these recipients within the last 30 seconds.',
    });
  }

  try {
    const matchedUsers = [];
    const missingTokenUsers = [];

    for (const id of userIds) {
      const user = await findWalletUser(id);
      if (user && typeof user.fcm_token === 'string' && user.fcm_token.trim().length > 10) {
        matchedUsers.push(user);
      } else {
        missingTokenUsers.push(String(id));
      }
    }

    const tokens = matchedUsers.map((u) => u.fcm_token);
    if (tokens.length === 0) {
      return res.status(404).json({
        success: false,
        message: 'None of the selected customers have an active FCM device token registered yet.',
        missingTokenUsers,
      });
    }

    const campaignId = `CMP_${Date.now()}`;
    const messageParts = buildFcmMessageParts({
      title,
      body,
      notificationType,
      imageUrl,
      actionUrl,
      screen,
      campaignId,
      data: { ...(req.body.data || {}), is_test: isTest ? 'true' : 'false' },
    });

    const stats = await dispatchFcmMulticastBatches({
      messaging,
      tokens,
      messageParts,
    });

    const failedTotal = stats.failureCount + missingTokenUsers.length;
    const statusLabel = stats.successCount > 0 && failedTotal === 0
      ? 'accepted'
      : stats.successCount > 0
        ? 'partial'
        : 'failed';

    await recordNotificationHistory({
      title: isTest ? `[TEST] ${title}` : title,
      body,
      type: isTest ? 'test' : 'selected_users',
      notificationType,
      targetAudience: `${userIds.length} Selected Customer(s)`,
      userId: userIds.slice(0, 5).join(', '),
      imageUrl,
      actionUrl,
      screen,
      intendedCount: userIds.length,
      acceptedCount: stats.successCount,
      failedCount: failedTotal,
      status: statusLabel,
      sentBy: req.adminUser?.identifier,
      campaignMeta: {
        campaignId,
        isTest,
        missingTokenUsers,
        uniqueDeviceCount: stats.uniqueDeviceCount,
        invalidTokensCleaned: stats.invalidTokensCleaned,
        failureSamples: stats.failureSamples,
      },
    });

    return res.json({
      success: stats.successCount > 0,
      campaignId,
      totalIntended: userIds.length,
      uniqueDeviceCount: stats.uniqueDeviceCount,
      successCount: stats.successCount,
      acceptedCount: stats.successCount,
      failureCount: failedTotal,
      missingTokenCount: missingTokenUsers.length,
      invalidTokensCleaned: stats.invalidTokensCleaned,
      status: statusLabel,
      deliveryNote: 'Firebase confirms acceptance by FCM servers; final device display depends on device connectivity.',
    });
  } catch (err) {
    console.error('[FCM Multi-User Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to dispatch notifications.' });
  }
});

// 3. Send targeted notification to a single customer by Phone / User ID
app.post('/api/notifications/send-to-user', verifyAdminRequest, notificationRateLimiter, async (req, res) => {
  const messaging = getFcmMessaging();
  if (!messaging) {
    return res.status(500).json({ error: 'Firebase Admin Messaging is not configured. Check serviceAccountKey.json.' });
  }

  const { userId, phone, isTest } = req.body;
  const rawTarget = String(userId || phone || '').trim();
  const validated = validateNotificationInput(req.body);

  if (!rawTarget) {
    return res.status(400).json({ error: 'Customer identifier (userId or phone) is required.' });
  }
  if (!validated.valid) {
    return res.status(400).json({ error: validated.error });
  }

  const { title, body, notificationType, imageUrl, actionUrl, screen } = validated.clean;

  try {
    const user =
      (await findWalletUser(rawTarget)) ||
      (phone ? await findWalletUser(phone) : null);

    if (!user || !user.fcm_token || String(user.fcm_token).trim().length <= 10) {
      return res.status(404).json({
        success: false,
        message: `Customer (${rawTarget}) does not have an active FCM token registered yet. They must sign in on the app at least once.`,
      });
    }

    const campaignId = `CMP_${Date.now()}`;
    const messageParts = buildFcmMessageParts({
      title,
      body,
      notificationType,
      imageUrl,
      actionUrl,
      screen,
      campaignId,
      data: { ...(req.body.data || {}), is_test: isTest ? 'true' : 'false' },
    });

    const message = {
      token: user.fcm_token,
      ...messageParts,
    };

    try {
      const messageId = await messaging.send(message);
      console.log(`[FCM Direct] Notification accepted for ${user.id} (${messageId})`);

      await recordNotificationHistory({
        title: isTest ? `[TEST] ${title}` : title,
        body,
        type: isTest ? 'test' : 'direct',
        notificationType,
        targetAudience: user.full_name ? `${user.full_name} (${user.mobile || user.id})` : String(user.id),
        userId: String(user.id),
        imageUrl,
        actionUrl,
        screen,
        intendedCount: 1,
        acceptedCount: 1,
        failedCount: 0,
        status: 'accepted',
        sentBy: req.adminUser?.identifier,
        campaignMeta: { campaignId, messageId, isTest: Boolean(isTest) },
      });

      return res.json({
        success: true,
        campaignId,
        messageId,
        customerName: user.full_name || user.mobile || user.id,
        acceptedCount: 1,
        failureCount: 0,
        deliveryNote: 'Accepted by Firebase Cloud Messaging for delivery.',
      });
    } catch (sendErr) {
      let cleaned = 0;
      if (isInvalidFcmTokenError(sendErr)) {
        cleaned = await cleanInvalidFcmTokens([user.fcm_token]);
      }
      await recordNotificationHistory({
        title: isTest ? `[TEST] ${title}` : title,
        body,
        type: isTest ? 'test' : 'direct',
        notificationType,
        targetAudience: user.full_name ? `${user.full_name} (${user.mobile || user.id})` : String(user.id),
        userId: String(user.id),
        imageUrl,
        actionUrl,
        screen,
        intendedCount: 1,
        acceptedCount: 0,
        failedCount: 1,
        status: 'failed',
        sentBy: req.adminUser?.identifier,
        campaignMeta: { campaignId, error: sendErr.message, invalidTokensCleaned: cleaned },
      });
      throw sendErr;
    }
  } catch (err) {
    console.error('[FCM Direct Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to send direct notification.' });
  }
});

// 4. Send Order Status notification when order state changes in Admin Panel
app.post('/api/notifications/order-status', verifyAdminRequest, notificationRateLimiter, async (req, res) => {
  const messaging = getFcmMessaging();
  if (!messaging) {
    return res.status(500).json({ error: 'Firebase Admin Messaging is not configured. Check serviceAccountKey.json.' });
  }

  const { orderId, userId, newStatus, riderName, riderPhone } = req.body;
  if (!orderId || !newStatus) {
    return res.status(400).json({ error: 'orderId and newStatus are required.' });
  }

  const shortId = String(orderId).slice(0, 8);
  const statusConfig = {
    confirmed: {
      title: 'Order Confirmed! 🥕',
      body: `Your Sabzee order #${shortId} has been confirmed. Fresh veggies are being packed right now!`,
    },
    accepted: {
      title: 'Order Accepted! 🥕',
      body: `Your Sabzee order #${shortId} has been accepted and is being prepared.`,
    },
    packing: {
      title: 'Packing Your Order! 🥬',
      body: `Fresh veggies & groceries for order #${shortId} are being carefully packed.`,
    },
    out_for_delivery: {
      title: 'Out for Delivery! 🛵',
      body: `Your order #${shortId} is on its way with ${riderName || 'our delivery partner'}${riderPhone ? ` (${riderPhone})` : ''}. Stay ready!`,
    },
    delivered: {
      title: 'Order Delivered! 🥗',
      body: `Your fresh items for order #${shortId} have been delivered safely. Thank you for shopping with SabzeeWala!`,
    },
    cancelled: {
      title: 'Order Cancelled ❌',
      body: `Your order #${shortId} was cancelled. If paid online, your refund is processed automatically.`,
    },
  };

  const alert = statusConfig[String(newStatus).toLowerCase()];
  if (!alert) {
    return res.json({ success: true, message: `No push notification configured for status: ${newStatus}` });
  }

  try {
    let fcmToken = null;
    let targetUser = userId;

    if (!targetUser) {
      const { data: order } = await supabase
        .from('orders')
        .select('user_id')
        .eq('id', orderId)
        .maybeSingle();
      targetUser = order?.user_id;
    }

    if (targetUser) {
      const user = await findWalletUser(targetUser);
      fcmToken = user?.fcm_token;
    }

    if (!fcmToken) {
      console.log(`[FCM Order Alert] No active FCM token found for customer: ${targetUser}`);
      return res.json({
        success: false,
        message: 'Order updated, but customer has no active device token registered.',
      });
    }

    const messageParts = buildFcmMessageParts({
      title: alert.title,
      body: alert.body,
      notificationType: newStatus === 'out_for_delivery' || newStatus === 'delivered' ? 'delivery' : 'order',
      screen: 'orders',
      data: {
        orderId: String(orderId),
        status: String(newStatus),
      },
    });

    try {
      const messageId = await messaging.send({
        token: fcmToken,
        ...messageParts,
      });
      console.log(`[FCM Order Alert] Sent status '${newStatus}' for order #${shortId} to ${targetUser}`);

      await recordNotificationHistory({
        title: alert.title,
        body: alert.body,
        type: 'order_status',
        notificationType: 'order',
        targetAudience: `Order #${shortId}`,
        userId: String(targetUser || ''),
        screen: 'orders',
        intendedCount: 1,
        acceptedCount: 1,
        failedCount: 0,
        status: 'accepted',
        sentBy: req.adminUser?.identifier,
        campaignMeta: { orderId, newStatus, messageId },
      });

      return res.json({ success: true, messageId, status: newStatus });
    } catch (sendErr) {
      if (isInvalidFcmTokenError(sendErr)) {
        await cleanInvalidFcmTokens([fcmToken]);
      }
      throw sendErr;
    }
  } catch (err) {
    console.error('[FCM Order Alert Error]:', err);
    return res.status(500).json({ error: err.message });
  }
});

// ============================================================================
// ADMIN REVIEWS, REFUNDS & RETURNS MANAGEMENT APIS (RELATIONAL & ORDER-SYNCED)
// ============================================================================

const MODULE_ROLE_ACCESS = {
  reviews: ['super_admin', 'admin', 'operations_manager', 'marketing_manager', 'support_agent'],
  refunds: ['super_admin', 'admin', 'operations_manager', 'order_delivery_manager', 'support_agent'],
  returns: ['super_admin', 'admin', 'operations_manager', 'order_delivery_manager', 'support_agent'],
};

function requireAdminModule(moduleKey) {
  return (req, res, next) => {
    const role = String(req.adminUser?.role || 'admin')
      .toLowerCase()
      .trim()
      .replace(/[\s-]+/g, '_');
    const allowed = MODULE_ROLE_ACCESS[moduleKey] || ['super_admin', 'admin'];
    if (allowed.includes(role) || role === 'super_admin' || role === 'admin') {
      return next();
    }
    return res.status(403).json({
      error: `Forbidden: Role "${role}" does not have permission for "${moduleKey}".`,
    });
  };
}

function isMissingRelationError(err) {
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

function computeOrderOriginalTotal(order, orderItems = []) {
  const explicitTotal = Number(order?.total || 0);
  if (explicitTotal > 0) return Number(explicitTotal.toFixed(2));
  const itemsSum = (orderItems || []).reduce(
    (sum, item) => sum + Number(item.price || 0) * Number(item.quantity || 0),
    0
  );
  return Number((itemsSum + Number(order?.delivery_fee || 0)).toFixed(2));
}

function computeOrderFinancialRefundStats({ order, orderItems = [], allRefunds = [], walletRefundTxs = [] }) {
  const originalOrderTotal = computeOrderOriginalTotal(order, orderItems);
  const orderIdStr = String(order?.id || '');
  const activeRefunds = (allRefunds || []).filter(
    (r) => String(r.order_id) === orderIdStr && String(r.status).toLowerCase() !== 'rejected'
  );
  const completedRefunds = activeRefunds.filter((r) => String(r.status).toLowerCase() === 'completed');
  const linkedWalletTxIds = new Set(activeRefunds.map((r) => r.wallet_transaction_id).filter(Boolean));

  // Include historical standalone wallet_transactions (type='refund') tied to this order without double-counting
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

const inFlightWalletLocks = new Map();

async function withUserWalletLock(userKey, taskFn) {
  const key = normalizePhone(userKey).slice(-10) || String(userKey || '');
  const prev = inFlightWalletLocks.get(key) || Promise.resolve();
  let releaseNext;
  const gate = new Promise((resolve) => {
    releaseNext = resolve;
  });
  const chained = prev.then(() => gate).catch(() => gate);
  inFlightWalletLocks.set(key, chained);
  try {
    await prev.catch(() => {});
    return await taskFn();
  } finally {
    releaseNext();
    if (inFlightWalletLocks.get(key) === chained) {
      inFlightWalletLocks.delete(key);
    }
  }
}

async function adjustUserWalletBalanceAtomic(targetUserId, delta) {
  const numericDelta = Number(delta);
  if (!targetUserId || !Number.isFinite(numericDelta)) {
    throw new Error('Invalid userId or wallet balance delta');
  }

  // 1. Prefer Postgres row-locked RPC when deployed in Supabase SQL
  if (typeof supabase.rpc === 'function') {
    try {
      const { data: rpcBal, error: rpcErr } = await supabase.rpc('adjust_wallet_balance', {
        p_user_id: String(targetUserId),
        p_delta: numericDelta,
      });
      if (!rpcErr && rpcBal !== null && rpcBal !== undefined && !Number.isNaN(Number(rpcBal))) {
        return {
          previousBalance: Number((Number(rpcBal) - numericDelta).toFixed(2)),
          nextBalance: Number(Number(rpcBal).toFixed(2)),
          usedRpc: true,
        };
      }
      if (rpcErr && !/function|schema cache|42883|PGRST202/i.test(rpcErr.message || rpcErr.code || '')) {
        console.warn('[Wallet RPC Warning]:', rpcErr.message);
      }
    } catch (_) {}
  }

  // 2. Compare-and-swap retry fallback serialized via in-process per-user lock
  for (let attempt = 1; attempt <= 3; attempt++) {
    const { data: row, error: readErr } = await supabase
      .from('users')
      .select('id, wallet_balance')
      .eq('id', targetUserId)
      .maybeSingle();
    if (readErr) throw new Error(`Failed to read wallet balance: ${readErr.message}`);
    if (!row) throw new Error(`User (${targetUserId}) not found in users table`);

    const currentBalance = Number(row.wallet_balance || 0);
    const nextBalance = Math.max(0, Number((currentBalance + numericDelta).toFixed(2)));
    let updateQuery = supabase
      .from('users')
      .update({ wallet_balance: nextBalance })
      .eq('id', targetUserId);
    if (row.wallet_balance == null) {
      if (typeof updateQuery.is === 'function') {
        updateQuery = updateQuery.is('wallet_balance', null);
      }
    } else {
      updateQuery = updateQuery.eq('wallet_balance', row.wallet_balance);
    }
    const { data: updatedRows, error: updateErr } = await updateQuery.select('id, wallet_balance');

    if (updateErr) {
      throw new Error(`Failed to update wallet balance: ${updateErr.message}`);
    }
    if (updatedRows && updatedRows.length > 0) {
      return {
        previousBalance: currentBalance,
        nextBalance: Number(updatedRows[0].wallet_balance ?? nextBalance),
        usedRpc: false,
      };
    }
  }
  throw new Error('Concurrent wallet update detected; please retry.');
}

async function resolveOptionalCallerAuth(req) {
  const authHeader = String(req.headers?.authorization || '');
  if (!authHeader.startsWith('Bearer ')) {
    if (process.env.REQUIRE_CUSTOMER_JWT === 'true') {
      const err = new Error('Authentication required. Please log in again.');
      err.statusCode = 401;
      throw err;
    }
    return { authenticated: false, isAdmin: false, phone: '', last10: '' };
  }
  const token = authHeader.slice(7).trim();
  let decoded;
  try {
    decoded = jwt.verify(token, JWT_SECRET);
  } catch (_) {
    const err = new Error('Invalid or expired session token.');
    err.statusCode = 401;
    throw err;
  }
  const role = String(decoded?.role || '').toLowerCase();
  let isAdmin = false;
  if (role && role !== 'customer') {
    const adm = await resolveActiveAdmin({ phone: decoded.phone, email: decoded.email });
    if (adm) isAdmin = true;
  }
  const digits = normalizePhone(decoded?.phone || '');
  return {
    authenticated: true,
    isAdmin,
    phone: digits,
    last10: digits.slice(-10),
    email: decoded?.email || '',
  };
}

function isCallerOwnerOfIdentifier(caller, targetIdOrPhone) {
  if (!caller?.authenticated) return true;
  if (caller.isAdmin) return true;
  const targetLast10 = normalizePhone(targetIdOrPhone).slice(-10);
  if (!caller.last10 || !targetLast10) return false;
  return caller.last10 === targetLast10;
}

async function executeWalletRefundCredit({ userId, orderId, amount, refundId, reason }) {
  const numericAmount = Number(amount);
  if (!Number.isFinite(numericAmount) || numericAmount <= 0) {
    throw new Error('Invalid wallet refund amount.');
  }

  return withUserWalletLock(userId, async () => {
    // Idempotency guard: never credit the same refundId twice
    const tag = `[${refundId}]`;
    const { data: existingTx } = await supabase
      .from('wallet_transactions')
      .select('*')
      .eq('type', 'refund')
      .ilike('description', `%${tag}%`)
      .limit(1);

    if (Array.isArray(existingTx) && existingTx.length > 0) {
      const userRow = await findWalletUser(userId);
      return {
        alreadyProcessed: true,
        transaction: existingTx[0],
        newBalance: Number(userRow?.wallet_balance || 0),
      };
    }

    const user = await findWalletUser(userId);
    if (!user) {
      throw new Error(`Customer (${userId}) not found in users table.`);
    }

    const { previousBalance, nextBalance } = await adjustUserWalletBalanceAtomic(user.id, numericAmount);

    const description = `Refund ${tag} for Order #${orderId}${reason ? ` - ${reason}` : ''}`;
    const { data: txRow, error: txErr } = await supabase
      .from('wallet_transactions')
      .insert({
        user_id: user.id,
        amount: numericAmount,
        type: 'refund',
        order_id: orderId,
        description,
        status: 'completed',
      })
      .select()
      .maybeSingle();

    if (txErr || !txRow) {
      // Compensating atomic rollback so wallet balance never drifts without a transaction audit record
      await adjustUserWalletBalanceAtomic(user.id, -numericAmount).catch(() =>
        supabase.from('users').update({ wallet_balance: previousBalance }).eq('id', user.id)
      );
      throw new Error(`Failed to record refund wallet transaction: ${txErr?.message || 'Unknown error'}`);
    }

    // Best-effort FCM alert to customer
    const messaging = getFcmMessaging();
    if (messaging && user.fcm_token) {
      try {
        await messaging.send({
          token: user.fcm_token,
          notification: {
            title: 'Refund Credited to Wallet 💸',
            body: `₹${numericAmount.toFixed(0)} for Order #${orderId} has been credited to your SabzeeWala Wallet.`,
          },
          data: { screen: 'wallet', orderId: String(orderId), refundId: String(refundId) },
          android: { priority: 'high', notification: { channelId: 'sabzee_orders_channel', sound: 'default' } },
        });
      } catch (fcmErr) {
        if (isInvalidFcmTokenError(fcmErr)) {
          await cleanInvalidFcmTokens([user.fcm_token]);
        }
      }
    }

    return { alreadyProcessed: false, transaction: txRow, newBalance: nextBalance };
  });
}

// -------------------------------------------------------------
// 1. Reviews Management Endpoints
// -------------------------------------------------------------
app.get('/api/admin/reviews', verifyAdminRequest, requireAdminModule('reviews'), async (req, res) => {
  try {
    const statusFilter = String(req.query.status || '').trim().toLowerCase();
    const productFilter = String(req.query.productId || '').trim();
    const ratingFilter = Number(req.query.rating || 0);
    const search = String(req.query.q || '').trim().toLowerCase();

    let query = supabase.from('reviews').select('*').order('created_at', { ascending: false }).limit(500);
    if (statusFilter && statusFilter !== 'all') query = query.eq('status', statusFilter);
    if (productFilter && productFilter !== 'all') query = query.eq('product_id', productFilter);
    if (ratingFilter >= 1 && ratingFilter <= 5) query = query.eq('rating', ratingFilter);

    const { data: reviewRows, error } = await query;
    if (error) {
      if (isMissingRelationError(error)) {
        return res.json({
          success: true,
          tableMissing: true,
          table: 'reviews',
          reviews: [],
          products: [],
          message: 'Database table "reviews" does not exist yet. Run the schema SQL in Supabase SQL Editor.',
        });
      }
      throw error;
    }

    const [{ data: prodRows }, { data: userRows }, { data: orderRows }] = await Promise.all([
      supabase.from('products').select('id, name, image_url, status').order('name', { ascending: true }),
      supabase.from('users').select('id, full_name, mobile'),
      supabase.from('orders').select('id, order_number, total, created_at, order_status'),
    ]);

    const prodMap = new Map((prodRows || []).map((p) => [String(p.id), p]));
    const userMap = new Map((userRows || []).map((u) => [String(u.id), u]));
    const orderMap = new Map((orderRows || []).map((o) => [String(o.id), o]));

    let enriched = (reviewRows || []).map((r) => {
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

    if (search) {
      enriched = enriched.filter(
        (r) =>
          String(r.product_name || '').toLowerCase().includes(search) ||
          String(r.customer_name || '').toLowerCase().includes(search) ||
          String(r.customer_phone || '').toLowerCase().includes(search) ||
          String(r.comment || '').toLowerCase().includes(search) ||
          String(r.order_id || '').toLowerCase().includes(search)
      );
    }

    return res.json({
      success: true,
      tableMissing: false,
      reviews: enriched,
      products: prodRows || [],
    });
  } catch (err) {
    console.error('[Admin Reviews GET Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to load reviews.' });
  }
});

app.patch('/api/admin/reviews/:id', verifyAdminRequest, requireAdminModule('reviews'), async (req, res) => {
  try {
    const { id } = req.params;
    const nextStatus = String(req.body.status || '').toLowerCase().trim();
    const moderationNote = String(req.body.moderationNote || '').trim();
    if (!['pending', 'approved', 'rejected'].includes(nextStatus)) {
      return res.status(400).json({ error: 'Invalid review status. Use pending, approved, or rejected.' });
    }

    const { data, error } = await supabase
      .from('reviews')
      .update({
        status: nextStatus,
        moderation_note: moderationNote || null,
        moderated_by: req.adminUser?.identifier || 'admin',
        moderated_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      })
      .eq('id', id)
      .select()
      .maybeSingle();

    if (error) {
      if (isMissingRelationError(error)) {
        return res.status(503).json({ tableMissing: true, error: 'Database table "reviews" does not exist yet.' });
      }
      throw error;
    }
    if (!data) return res.status(404).json({ error: 'Review not found.' });
    return res.json({ success: true, review: data });
  } catch (err) {
    return res.status(500).json({ error: err.message || 'Failed to update review.' });
  }
});

app.delete('/api/admin/reviews/:id', verifyAdminRequest, requireAdminModule('reviews'), async (req, res) => {
  try {
    const { id } = req.params;
    const { data, error } = await supabase.from('reviews').delete().eq('id', id).select('id').maybeSingle();
    if (error) {
      if (isMissingRelationError(error)) {
        return res.status(503).json({ tableMissing: true, error: 'Database table "reviews" does not exist yet.' });
      }
      throw error;
    }
    if (!data) return res.status(404).json({ error: 'Review not found.' });
    return res.json({ success: true, deletedId: data.id });
  } catch (err) {
    return res.status(500).json({ error: err.message || 'Failed to delete review.' });
  }
});

// -------------------------------------------------------------
// 2. Refunds Management Endpoints (Synced with Orders & Wallet)
// -------------------------------------------------------------
app.get('/api/admin/refunds', verifyAdminRequest, requireAdminModule('refunds'), async (_req, res) => {
  try {
    const [refRes, ordRes, itemsRes, usersRes, wtxRes] = await Promise.all([
      supabase.from('refunds').select('*').order('created_at', { ascending: false }).limit(500),
      supabase.from('orders').select('*').order('created_at', { ascending: false }).limit(500),
      supabase.from('order_items').select('*'),
      supabase.from('users').select('id, full_name, mobile, wallet_balance'),
      supabase.from('wallet_transactions').select('*').eq('type', 'refund').order('created_at', { ascending: false }),
    ]);

    const tableMissing = Boolean(refRes.error && isMissingRelationError(refRes.error));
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
    const orderSummaryMap = new Map(orderSummaries.map((s) => [String(s.id), s]));

    const linkedTxIds = new Set(refundRows.map((r) => r.wallet_transaction_id).filter(Boolean));
    const standaloneWalletRefunds = walletRefundTxs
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
          original_order_amount: ord ? computeOrderOriginalTotal(ord, itemsByOrder.get(String(ord.id))) : Number(tx.amount || 0),
          refund_amount: Number(tx.amount || 0),
          reason: tx.description || 'Historical Wallet Refund',
          status: tx.status || 'completed',
          mode: 'wallet',
          payment_method: ord?.payment_method || 'WALLET',
          transaction_reference: tx.id,
          created_at: tx.created_at,
        };
      });

    const enrichedRefunds = refundRows.map((r) => {
      const ord = orderMap.get(String(r.order_id)) || {};
      const usr = userMap.get(String(r.user_id)) || {};
      const summary = orderSummaryMap.get(String(r.order_id));
      return {
        ...r,
        source: 'refunds_table',
        tracking_status: normalizeRefundTrackingStatus(r),
        order_number: ord.order_number || r.order_id,
        order_status: ord.order_status || ord.status,
        payment_status: ord.payment_status,
        payment_method: r.payment_method || ord.payment_method || '—',
        customer_name: r.customer_name || ord.customer_name || usr.full_name || 'Customer',
        customer_phone: r.customer_phone || ord.customer_phone || usr.mobile || r.user_id,
        order_eligible_remaining: summary ? summary.eligibleRefundable : 0,
      };
    });

    return res.json({
      success: true,
      tableMissing,
      table: tableMissing ? 'refunds' : null,
      refunds: enrichedRefunds,
      walletRefunds: standaloneWalletRefunds,
      orders: orderSummaries,
    });
  } catch (err) {
    console.error('[Admin Refunds GET Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to load refunds.' });
  }
});

app.post('/api/admin/refunds', verifyAdminRequest, requireAdminModule('refunds'), async (req, res) => {
  try {
    const orderId = String(req.body.orderId || '').trim();
    const refundAmount = Number(req.body.refundAmount);
    const reason = String(req.body.reason || '').trim();
    const mode = String(req.body.mode || 'wallet').toLowerCase().trim();
    const transactionReference = String(req.body.transactionReference || '').trim();
    const initialStatus = String(req.body.status || 'pending').toLowerCase().trim();

    if (!orderId || !reason || !Number.isFinite(refundAmount) || refundAmount <= 0) {
      return res.status(400).json({ error: 'orderId, positive refundAmount, and reason are required.' });
    }
    if (!['wallet', 'manual', 'gateway', 'upi', 'bank'].includes(mode)) {
      return res.status(400).json({ error: 'Invalid refund mode.' });
    }
    if (initialStatus === 'completed') {
      return res.status(400).json({
        error: 'Refund requests cannot be created directly as completed without processing confirmation.',
      });
    }

    const [{ data: order, error: ordErr }, { data: orderItems }, { data: existingRefunds, error: refErr }, { data: walletRefundTxs }] =
      await Promise.all([
        supabase.from('orders').select('*').eq('id', orderId).maybeSingle(),
        supabase.from('order_items').select('*').eq('order_id', orderId),
        supabase.from('refunds').select('*').eq('order_id', orderId),
        supabase.from('wallet_transactions').select('*').eq('type', 'refund').order('created_at', { ascending: false }).limit(1000),
      ]);

    if (refErr && isMissingRelationError(refErr)) {
      return res.status(503).json({ tableMissing: true, error: 'Database table "refunds" does not exist yet.' });
    }
    if (ordErr) throw ordErr;
    if (!order) return res.status(404).json({ error: `Order #${orderId} not found.` });

    const stats = computeOrderFinancialRefundStats({
      order,
      orderItems: orderItems || [],
      allRefunds: existingRefunds || [],
      walletRefundTxs: walletRefundTxs || [],
    });

    if (refundAmount > stats.eligibleRefundable + 0.001) {
      return res.status(400).json({
        error: `Refund ₹${refundAmount} exceeds remaining eligible refundable amount (₹${stats.eligibleRefundable}) for Order #${orderId}.`,
        eligibleRefundable: stats.eligibleRefundable,
        originalOrderTotal: stats.originalOrderTotal,
      });
    }

    // Prevent identical duplicate active pending refund
    const duplicatePending = (existingRefunds || []).find(
      (r) =>
        ['pending', 'approved', 'processing'].includes(String(r.status).toLowerCase()) &&
        Number(r.refund_amount) === refundAmount &&
        String(r.reason || '').toLowerCase() === reason.toLowerCase()
    );
    if (duplicatePending) {
      return res.status(409).json({ error: 'An identical active refund request already exists for this order.' });
    }

    const usr = await findWalletUser(order.user_id);
    const id = `REF_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
    const { data: created, error: insErr } = await supabase
      .from('refunds')
      .insert({
        id,
        order_id: order.id,
        return_id: req.body.returnId || null,
        user_id: usr?.id || order.user_id,
        customer_name: order.customer_name || usr?.full_name || 'Customer',
        customer_phone: order.customer_phone || usr?.mobile || order.user_id,
        original_order_amount: stats.originalOrderTotal,
        refund_amount: Number(refundAmount.toFixed(2)),
        reason,
        status: initialStatus === 'approved' ? 'approved' : 'pending',
        mode,
        payment_method: order.payment_method || 'ONLINE',
        transaction_reference: transactionReference || null,
        admin_notes: req.body.adminNotes ? String(req.body.adminNotes).trim() : null,
        processed_by: req.adminUser?.identifier || 'admin',
      })
      .select()
      .maybeSingle();

    if (insErr) throw insErr;
    return res.status(201).json({ success: true, refund: created });
  } catch (err) {
    console.error('[Admin Refunds POST Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to create refund request.' });
  }
});

app.patch('/api/admin/refunds/:id', verifyAdminRequest, requireAdminModule('refunds'), async (req, res) => {
  try {
    const { id } = req.params;
    const nextStatus = String(req.body.status || '').toLowerCase().trim();
    const transactionReference = String(req.body.transactionReference || '').trim();
    const adminNotes = String(req.body.adminNotes || '').trim();

    if (!['pending', 'approved', 'processing', 'completed', 'failed', 'rejected'].includes(nextStatus)) {
      return res.status(400).json({ error: 'Invalid refund status.' });
    }

    const { data: refund, error: fetchErr } = await supabase.from('refunds').select('*').eq('id', id).maybeSingle();
    if (fetchErr && isMissingRelationError(fetchErr)) {
      return res.status(503).json({ tableMissing: true, error: 'Database table "refunds" does not exist yet.' });
    }
    if (fetchErr) throw fetchErr;
    if (!refund) return res.status(404).json({ error: 'Refund record not found.' });

    if (String(refund.status).toLowerCase() === 'completed') {
      return res.status(409).json({
        error: 'Completed refunds are finalized financial records and cannot be reprocessed or altered.',
      });
    }

    let walletTxId = refund.wallet_transaction_id || null;
    let finalRef = transactionReference || refund.transaction_reference || null;
    let gatewayRefundId = refund.gateway_refund_id || null;
    let refundArn = refund.refund_arn || null;
    let gatewayStatus = refund.gateway_status || null;
    let completedAt = null;

    if (nextStatus === 'completed') {
      const [{ data: order }, { data: orderItems }, { data: allOrderRefunds }, { data: walletRefundTxs }] =
        await Promise.all([
          supabase.from('orders').select('*').eq('id', refund.order_id).maybeSingle(),
          supabase.from('order_items').select('*').eq('order_id', refund.order_id),
          supabase.from('refunds').select('*').eq('order_id', refund.order_id),
          supabase.from('wallet_transactions').select('*').eq('type', 'refund').order('created_at', { ascending: false }).limit(1000),
        ]);

      if (!order) return res.status(404).json({ error: `Associated order #${refund.order_id} not found.` });

      // Check remaining eligible balance excluding THIS refund row
      const otherRefunds = (allOrderRefunds || []).filter((r) => String(r.id) !== String(refund.id));
      const stats = computeOrderFinancialRefundStats({
        order,
        orderItems: orderItems || [],
        allRefunds: otherRefunds,
        walletRefundTxs: walletRefundTxs || [],
      });

      if (Number(refund.refund_amount) > stats.eligibleRefundable + 0.001) {
        return res.status(400).json({
          error: `Cannot complete refund of ₹${refund.refund_amount}: only ₹${stats.eligibleRefundable} remains eligible on Order #${order.id}.`,
        });
      }

      const modeLower = String(refund.mode || '').toLowerCase();
      if (modeLower === 'wallet') {
        const walletRes = await executeWalletRefundCredit({
          userId: refund.user_id,
          orderId: refund.order_id,
          amount: refund.refund_amount,
          refundId: refund.id,
          reason: refund.reason,
        });
        walletTxId = walletRes.transaction?.id || null;
        finalRef = finalRef || walletTxId || refund.id;
        gatewayStatus = 'SUCCESS';
      } else if (modeLower === 'gateway') {
        // Strict rule: NEVER allow falsely marking a Cashfree gateway refund completed without gateway confirmation
        const gwCheck = await fetchCashfreeGatewayRefundStatus({
          orderId: refund.order_id,
          refundId: refund.id,
        });
        if (gwCheck.outcome !== 'completed' && gwCheck.dbStatus !== 'completed') {
          return res.status(400).json({
            error: `Cashfree gateway has not confirmed REFUND_SUCCESS yet (current gateway status: ${gwCheck.gatewayStatus || gwCheck.trackingStatus}). Use Sync Gateway Status instead of manually forcing completion.`,
          });
        }
        gatewayRefundId = gwCheck.cfRefundId || gatewayRefundId;
        refundArn = gwCheck.refundArn || refundArn;
        gatewayStatus = gwCheck.gatewayStatus || 'SUCCESS';
        finalRef = gwCheck.refundArn || gwCheck.cfRefundId || finalRef || refund.id;
      } else if (!finalRef) {
        return res.status(400).json({
          error: 'A verified gateway/UPI/bank transaction reference is required before marking a non-wallet refund completed.',
        });
      }

      completedAt = new Date().toISOString();

      // Synchronize order payment_status cleanly while preserving original order.total
      const newCompletedTotal = Number((stats.completedAmount + Number(refund.refund_amount)).toFixed(2));
      const nextPaymentStatus =
        newCompletedTotal >= stats.originalOrderTotal - 0.01 ? 'refunded' : 'partially_refunded';
      await safeUpdateOrderRecord(order.id, {
        payment_status: nextPaymentStatus,
        updated_at: new Date().toISOString(),
      });
    }

    const nextAudit = appendRefundAuditEntry(refund.audit_trail, {
      actor: req.adminUser?.identifier || 'admin',
      fromStatus: normalizeRefundTrackingStatus(refund),
      toStatus: nextStatus === 'completed' ? 'REFUND_SUCCESS' : nextStatus.toUpperCase(),
      gatewayStatus: gatewayStatus || refund.gateway_status,
      note: adminNotes || `Updated via Admin Refunds to ${nextStatus}`,
    });

    const updated = await safeUpdateRefund(id, {
      status: nextStatus,
      transaction_reference: finalRef,
      gateway_refund_id: gatewayRefundId,
      refund_arn: refundArn,
      gateway_status: gatewayStatus,
      wallet_transaction_id: walletTxId,
      admin_notes: adminNotes || refund.admin_notes,
      processed_by: req.adminUser?.identifier || 'admin',
      completed_at: completedAt,
      audit_trail: nextAudit,
      updated_at: new Date().toISOString(),
    });

    return res.json({
      success: true,
      refund: { ...updated, tracking_status: normalizeRefundTrackingStatus(updated) },
    });
  } catch (err) {
    console.error('[Admin Refunds PATCH Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to update refund.' });
  }
});

// Sync or initiate Cashfree Gateway refund from Admin Panel (verified against gateway)
app.post('/api/admin/refunds/:id/sync-gateway', verifyAdminRequest, requireAdminModule('refunds'), async (req, res) => {
  try {
    const { id } = req.params;
    const { data: refund, error: fetchErr } = await supabase.from('refunds').select('*').eq('id', id).maybeSingle();
    if (fetchErr) throw fetchErr;
    if (!refund) return res.status(404).json({ error: 'Refund record not found.' });

    if (String(refund.mode).toLowerCase() !== 'gateway') {
      return res.status(400).json({ error: 'Gateway sync applies only to Cashfree gateway refunds.' });
    }
    if (String(refund.status).toLowerCase() === 'completed') {
      return res.json({
        success: true,
        refund: { ...refund, tracking_status: normalizeRefundTrackingStatus(refund) },
      });
    }

    const synced = await syncOrInitiateExistingGatewayRefund({
      refundRow: refund,
      actor: req.adminUser?.identifier || 'admin',
      allowInitiate: ['pending', 'approved', 'failed', 'rejected'].includes(String(refund.status).toLowerCase()),
    });
    return res.json({ success: true, refund: synced });
  } catch (err) {
    console.error('[Admin Refund Gateway Sync Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to sync Cashfree refund status.' });
  }
});

// -------------------------------------------------------------
// 3. Returns Management Endpoints (Synced with Order Items & Stock)
// -------------------------------------------------------------
app.get('/api/admin/returns', verifyAdminRequest, requireAdminModule('returns'), async (_req, res) => {
  try {
    const [retRes, ordRes, itemsRes, prodRes, usersRes, refRes, wtxRes] = await Promise.all([
      supabase.from('returns').select('*').order('created_at', { ascending: false }).limit(500),
      supabase.from('orders').select('*').order('created_at', { ascending: false }).limit(500),
      supabase.from('order_items').select('*'),
      supabase.from('products').select('id, name, image_url'),
      supabase.from('users').select('id, full_name, mobile'),
      supabase.from('refunds').select('*'),
      supabase.from('wallet_transactions').select('*').eq('type', 'refund'),
    ]);

    const tableMissing = Boolean(retRes.error && isMissingRelationError(retRes.error));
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

    const enrichedReturns = returnRows.map((r) => {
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

    const refundRows = refRes.error ? [] : refRes.data || [];
    const walletRefundTxs = wtxRes.error ? [] : wtxRes.data || [];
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

    return res.json({
      success: true,
      tableMissing,
      table: tableMissing ? 'returns' : null,
      returns: enrichedReturns,
      orders: ordersWithItems,
    });
  } catch (err) {
    console.error('[Admin Returns GET Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to load returns.' });
  }
});

app.post('/api/admin/returns', verifyAdminRequest, requireAdminModule('returns'), async (req, res) => {
  try {
    const orderId = String(req.body.orderId || '').trim();
    const orderItemId = String(req.body.orderItemId || '').trim();
    const returnedQuantity = Math.floor(Number(req.body.returnedQuantity));
    const reason = String(req.body.reason || '').trim();
    const createRefund = Boolean(req.body.createRefund);

    if (!orderId || !orderItemId || !reason || !Number.isFinite(returnedQuantity) || returnedQuantity <= 0) {
      return res.status(400).json({
        error: 'orderId, orderItemId, positive integer returnedQuantity, and reason are required.',
      });
    }

    const [{ data: order }, { data: item }, { data: existingReturns, error: retErr }] = await Promise.all([
      supabase.from('orders').select('*').eq('id', orderId).maybeSingle(),
      supabase.from('order_items').select('*').eq('id', orderItemId).eq('order_id', orderId).maybeSingle(),
      supabase.from('returns').select('*').eq('order_item_id', orderItemId),
    ]);

    if (retErr && isMissingRelationError(retErr)) {
      return res.status(503).json({ tableMissing: true, error: 'Database table "returns" does not exist yet.' });
    }
    if (!order) return res.status(404).json({ error: `Order #${orderId} not found.` });
    if (!item) return res.status(404).json({ error: 'Selected order item does not belong to this order.' });

    const purchasedQuantity = Number(item.quantity || 0);
    const alreadyReturned = (existingReturns || [])
      .filter((r) => String(r.status).toLowerCase() !== 'rejected')
      .reduce((s, r) => s + Number(r.returned_quantity || 0), 0);
    const remainingQty = Math.max(0, purchasedQuantity - alreadyReturned);

    if (returnedQuantity > remainingQty) {
      return res.status(400).json({
        error: `Cannot return ${returnedQuantity} unit(s) of "${item.product_name}": only ${remainingQty} of ${purchasedQuantity} purchased unit(s) remain eligible.`,
        remainingReturnableQuantity: remainingQty,
      });
    }

    const { data: prod } = item.product_id
      ? await supabase.from('products').select('name, image_url').eq('id', item.product_id).maybeSingle()
      : { data: null };
    const usr = await findWalletUser(order.user_id);

    const unitPrice = Number(item.price || 0);
    const computedReturnValue = Number((unitPrice * returnedQuantity).toFixed(2));
    const returnId = `RET_${Date.now()}_${Math.floor(Math.random() * 1000)}`;

    let linkedRefundId = null;
    if (createRefund && computedReturnValue > 0) {
      const [{ data: ordItems }, { data: allRefs }, { data: wtx }] = await Promise.all([
        supabase.from('order_items').select('*').eq('order_id', orderId),
        supabase.from('refunds').select('*').eq('order_id', orderId),
        supabase.from('wallet_transactions').select('*').eq('type', 'refund').order('created_at', { ascending: false }).limit(1000),
      ]);
      const fin = computeOrderFinancialRefundStats({
        order,
        orderItems: ordItems || [],
        allRefunds: allRefs || [],
        walletRefundTxs: wtx || [],
      });
      const cappedAmount = Math.min(computedReturnValue, fin.eligibleRefundable);
      if (cappedAmount > 0) {
        const refId = `REF_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
        const { data: refRow, error: refCreateErr } = await supabase
          .from('refunds')
          .insert({
            id: refId,
            order_id: order.id,
            return_id: returnId,
            user_id: usr?.id || order.user_id,
            customer_name: order.customer_name || usr?.full_name || 'Customer',
            customer_phone: order.customer_phone || usr?.mobile || order.user_id,
            original_order_amount: fin.originalOrderTotal,
            refund_amount: cappedAmount,
            reason: `Return (${returnedQuantity}x ${item.product_name}): ${reason}`,
            status: 'pending',
            mode: 'wallet',
            payment_method: order.payment_method || 'ONLINE',
            processed_by: req.adminUser?.identifier || 'admin',
          })
          .select('id')
          .maybeSingle();
        if (!refCreateErr && refRow) linkedRefundId = refRow.id;
      }
    }

    const { data: createdReturn, error: insErr } = await supabase
      .from('returns')
      .insert({
        id: returnId,
        order_id: order.id,
        order_item_id: item.id,
        product_id: item.product_id || null,
        variant_id: item.variant_id || null,
        user_id: usr?.id || order.user_id,
        customer_name: order.customer_name || usr?.full_name || 'Customer',
        customer_phone: order.customer_phone || usr?.mobile || order.user_id,
        product_name: item.product_name || prod?.name || 'Product',
        product_image: prod?.image_url || null,
        unit_price: unitPrice,
        purchased_quantity: purchasedQuantity,
        returned_quantity: returnedQuantity,
        refund_amount: computedReturnValue,
        reason,
        status: 'requested',
        restocked: false,
        refund_id: linkedRefundId,
        admin_notes: req.body.adminNotes ? String(req.body.adminNotes).trim() : null,
        processed_by: req.adminUser?.identifier || 'admin',
      })
      .select()
      .maybeSingle();

    if (insErr) throw insErr;
    return res.status(201).json({ success: true, returnRecord: createdReturn, linkedRefundId });
  } catch (err) {
    console.error('[Admin Returns POST Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to create return request.' });
  }
});

app.patch('/api/admin/returns/:id', verifyAdminRequest, requireAdminModule('returns'), async (req, res) => {
  try {
    const { id } = req.params;
    const nextStatus = String(req.body.status || '').toLowerCase().trim();
    const adminNotes = String(req.body.adminNotes || '').trim();
    const shouldRestock = nextStatus === 'restocked' || Boolean(req.body.restockInventory);

    const allowedStatuses = ['requested', 'approved', 'pickup_scheduled', 'picked_up', 'completed', 'restocked', 'rejected'];
    if (!allowedStatuses.includes(nextStatus)) {
      return res.status(400).json({ error: 'Invalid return status.' });
    }

    const { data: ret, error: fetchErr } = await supabase.from('returns').select('*').eq('id', id).maybeSingle();
    if (fetchErr && isMissingRelationError(fetchErr)) {
      return res.status(503).json({ tableMissing: true, error: 'Database table "returns" does not exist yet.' });
    }
    if (fetchErr) throw fetchErr;
    if (!ret) return res.status(404).json({ error: 'Return request not found.' });

    let restockedFlag = Boolean(ret.restocked);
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

    const completedAt =
      nextStatus === 'completed' || nextStatus === 'restocked' ? ret.completed_at || new Date().toISOString() : ret.completed_at;

    const { data: updated, error: updErr } = await supabase
      .from('returns')
      .update({
        status: nextStatus,
        restocked: restockedFlag,
        admin_notes: adminNotes || ret.admin_notes,
        processed_by: req.adminUser?.identifier || 'admin',
        completed_at: completedAt,
        updated_at: new Date().toISOString(),
      })
      .eq('id', id)
      .select()
      .maybeSingle();

    if (updErr) throw updErr;

    // Reject linked pending/approved refund cleanly when rejecting a return request
    if (nextStatus === 'rejected' && ret.refund_id) {
      try {
        const { data: linkedRef } = await supabase
          .from('refunds')
          .select('*')
          .eq('id', ret.refund_id)
          .maybeSingle();
        if (linkedRef && ['pending', 'approved'].includes(String(linkedRef.status || '').toLowerCase())) {
          await safeUpdateRefund(linkedRef.id, {
            status: 'rejected',
            admin_notes: adminNotes || 'Auto-rejected because associated return request was rejected',
            processed_by: req.adminUser?.identifier || 'admin',
            updated_at: new Date().toISOString(),
          });
        }
      } catch (linkErr) {
        console.warn('[Admin Returns] Linked refund rejection warning:', linkErr.message);
      }
    }

    // Sync order_status to 'returned' ONLY if all purchased units of the order are now returned/completed
    if (nextStatus === 'completed' || nextStatus === 'restocked') {
      const [{ data: orderItems }, { data: allOrderReturns }] = await Promise.all([
        supabase.from('order_items').select('id, quantity').eq('order_id', ret.order_id),
        supabase.from('returns').select('status, returned_quantity').eq('order_id', ret.order_id),
      ]);
      const totalPurchased = (orderItems || []).reduce((s, it) => s + Number(it.quantity || 0), 0);
      const totalCompletedReturned = (allOrderReturns || [])
        .filter((r) => ['completed', 'restocked'].includes(String(r.status).toLowerCase()))
        .reduce((s, r) => s + Number(r.returned_quantity || 0), 0);
      if (totalPurchased > 0 && totalCompletedReturned >= totalPurchased) {
        await safeUpdateOrderRecord(ret.order_id, {
          order_status: 'returned',
          updated_at: new Date().toISOString(),
        });
      }
    }

    return res.json({ success: true, returnRecord: updated });
  } catch (err) {
    console.error('[Admin Returns PATCH Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to update return request.' });
  }
});

// ============================================================================
// 4. 10-MINUTE ORDER CANCELLATION WINDOW & ORIGINAL-SOURCE GATEWAY REFUNDS
// ============================================================================

const CANCELLATION_WINDOW_MS = 10 * 60 * 1000;
const inFlightOrderCancellations = new Set();
const inFlightOrderRefunds = new Map();

function isOrderCancelledStatus(order) {
  const s1 = String(order?.order_status || '').toLowerCase();
  const s2 = String(order?.status || '').toLowerCase();
  return s1 === 'cancelled' || s1 === 'canceled' || s2 === 'cancelled' || s2 === 'canceled';
}

function normalizeRefundTrackingStatus(refundRow) {
  if (!refundRow) return 'NONE';
  const raw = String(refundRow.status || '').toLowerCase().trim();
  const gw = String(refundRow.gateway_status || '').toUpperCase().trim();
  const notes = String(refundRow.admin_notes || '').toUpperCase();

  if (raw === 'completed' || gw === 'SUCCESS') return 'REFUND_SUCCESS';
  if (raw === 'failed' || gw === 'FAILED' || gw === 'CANCELLED' || notes.includes('[REFUND_FAILED]')) {
    return 'REFUND_FAILED';
  }
  if (raw === 'processing' || gw === 'PENDING' || gw === 'ONHOLD') return 'REFUND_PROCESSING';
  if (raw === 'pending' || raw === 'approved') return 'REFUND_PENDING';
  if (raw === 'rejected') return 'REJECTED';
  return 'REFUND_PENDING';
}

function appendRefundAuditEntry(existingTrail, entry) {
  const list = Array.isArray(existingTrail) ? existingTrail.slice(-25) : [];
  list.push({
    at: new Date().toISOString(),
    ...entry,
  });
  return list;
}

async function safeUpdateOrderRecord(orderId, fields) {
  const { data, error } = await supabase
    .from('orders')
    .update(fields)
    .eq('id', orderId)
    .select()
    .maybeSingle();
  if (!error) return data;

  if (/column|schema cache|PGRST204/i.test(error.message || '')) {
    const { cancelled_at, cancellation_reason, status, updated_at, ...baseFields } = fields;
    if (Object.keys(baseFields).length === 0) return null;
    const retry = await supabase
      .from('orders')
      .update(baseFields)
      .eq('id', orderId)
      .select()
      .maybeSingle();
    if (retry.error) throw retry.error;
    return retry.data;
  }
  throw error;
}

async function resolveRefundedOrderPaymentStatus(orderId) {
  try {
    const [{ data: ord }, { data: ordItems }, { data: refs }, { data: wtx }] = await Promise.all([
      supabase.from('orders').select('*').eq('id', orderId).maybeSingle(),
      supabase.from('order_items').select('*').eq('order_id', orderId),
      supabase.from('refunds').select('*').eq('order_id', orderId),
      supabase.from('wallet_transactions').select('*').eq('type', 'refund').order('created_at', { ascending: false }).limit(1000),
    ]);
    if (!ord) return 'refunded';
    const stats = computeOrderFinancialRefundStats({
      order: ord,
      orderItems: ordItems || [],
      allRefunds: refs || [],
      walletRefundTxs: wtx || [],
    });
    if (stats.originalOrderTotal > 0 && stats.completedAmount + 0.01 < stats.originalOrderTotal) {
      return 'partially_refunded';
    }
    return 'refunded';
  } catch (_) {
    return 'refunded';
  }
}

async function restoreOrderStock(orderId) {
  try {
    const { data: items } = await supabase
      .from('order_items')
      .select('variant_id, quantity')
      .eq('order_id', orderId);
    if (!Array.isArray(items) || items.length === 0) return;

    for (const item of items) {
      const variantId = String(item.variant_id || '').trim();
      const qty = Math.max(0, parseInt(item.quantity || 0, 10) || 0);
      if (!variantId || qty <= 0) continue;

      const { data: vRow } = await supabase
        .from('product_variants')
        .select('stock_total, product_id')
        .eq('id', variantId)
        .maybeSingle();
      if (vRow && vRow.stock_total != null) {
        const currentStock = Math.max(0, parseInt(vRow.stock_total, 10) || 0);
        const nextStock = currentStock + qty;
        await supabase
          .from('product_variants')
          .update({ stock_total: nextStock })
          .eq('id', variantId);
        if (vRow.product_id && nextStock > 0) {
          await supabase.from('products').update({ status: 'active' }).eq('id', vRow.product_id).catch(() => {});
        }
      }
    }
  } catch (err) {
    console.warn(`[Stock Restore] Non-fatal stock restore warning for Order #${orderId}:`, err.message);
  }
}

const inFlightOnlinePaidTransitions = new Set();

async function transitionPendingOnlineOrderToPaidAndDeductStock(existingOrder, orderId) {
  const payStatus = String(existingOrder?.payment_status || '').toLowerCase();
  const payMethod = String(existingOrder?.payment_method || '').toUpperCase();
  if (['paid', 'refunded', 'partially_refunded'].includes(payStatus)) {
    return; // Never overwrite finalized or refunded payment states
  }
  if (inFlightOnlinePaidTransitions.has(orderId)) return;
  inFlightOnlinePaidTransitions.add(orderId);
  try {
    if (existingOrder) {
      const { data: flippedRows, error: flipErr } = await supabase
        .from('orders')
        .update({ payment_status: 'paid' })
        .eq('id', orderId)
        .eq('payment_status', existingOrder.payment_status || 'pending')
        .select('id');
      if (flipErr) {
        await safeUpdateOrderRecord(orderId, { payment_status: 'paid' });
      }
      const wonTransition = Array.isArray(flippedRows) && flippedRows.length > 0;
      if (wonTransition && payStatus === 'pending' && payMethod !== 'COD') {
        const { data: items } = await supabase
          .from('order_items')
          .select('variant_id, quantity')
          .eq('order_id', orderId);
        if (Array.isArray(items) && items.length > 0) {
          for (const item of items) {
            const vid = String(item.variant_id || '').trim();
            const qty = Math.max(0, parseInt(item.quantity || 0, 10) || 0);
            if (!vid || qty <= 0) continue;
            const { data: vRow } = await supabase
              .from('product_variants')
              .select('stock_total')
              .eq('id', vid)
              .maybeSingle();
            if (vRow && vRow.stock_total != null) {
              const cur = Math.max(0, parseInt(vRow.stock_total, 10) || 0);
              await supabase
                .from('product_variants')
                .update({ stock_total: Math.max(0, cur - qty) })
                .eq('id', vid);
            }
          }
        }
      }
    } else {
      await safeUpdateOrderRecord(orderId, { payment_status: 'paid' });
    }
  } finally {
    inFlightOnlinePaidTransitions.delete(orderId);
  }
}

async function safeInsertRefundRecord(payload) {
  const { data, error } = await supabase.from('refunds').insert(payload).select().maybeSingle();
  if (!error) return data;

  const isCheckErr = String(error.code) === '23514' || /check constraint/i.test(error.message || '');
  const isMissingCol = /column|schema cache|PGRST204/i.test(error.message || '');
  if (isCheckErr || isMissingCol) {
    const { gateway_refund_id, refund_arn, gateway_status, audit_trail, ...base } = payload;
    const cleanPayload = isMissingCol ? base : { ...payload };
    if (String(cleanPayload.status) === 'failed') {
      cleanPayload.status = 'rejected';
      cleanPayload.admin_notes = `${cleanPayload.admin_notes || ''} [REFUND_FAILED]`.trim();
    }
    const retry = await supabase.from('refunds').insert(cleanPayload).select().maybeSingle();
    if (retry.error) throw retry.error;
    return retry.data;
  }
  throw error;
}

async function safeUpdateRefund(refundId, fields) {
  const { data, error } = await supabase
    .from('refunds')
    .update(fields)
    .eq('id', refundId)
    .select()
    .maybeSingle();
  if (!error) return data;

  const isCheckErr = String(error.code) === '23514' || /check constraint/i.test(error.message || '');
  const isMissingCol = /column|schema cache|PGRST204/i.test(error.message || '');
  if (isCheckErr || isMissingCol) {
    const { gateway_refund_id, refund_arn, gateway_status, audit_trail, ...base } = fields;
    const cleanFields = isMissingCol ? base : { ...fields };
    if (String(cleanFields.status) === 'failed') {
      cleanFields.status = 'rejected';
      cleanFields.admin_notes = `${cleanFields.admin_notes || ''} [REFUND_FAILED]`.trim();
    }
    const retry = await supabase
      .from('refunds')
      .update(cleanFields)
      .eq('id', refundId)
      .select()
      .maybeSingle();
    if (retry.error) throw retry.error;
    return retry.data;
  }
  throw error;
}

function classifyCashfreeRefundStatus(gwStatus, errMsg = '') {
  const norm = String(gwStatus || '').toUpperCase().trim();
  if (norm === 'SUCCESS') {
    return { dbStatus: 'completed', trackingStatus: 'REFUND_SUCCESS' };
  }
  if (norm === 'PENDING' || norm === 'ONHOLD' || norm === 'PROCESSING') {
    return { dbStatus: 'processing', trackingStatus: 'REFUND_PROCESSING' };
  }
  if (norm === 'CANCELLED' || norm === 'FAILED' || errMsg) {
    return { dbStatus: 'failed', trackingStatus: 'REFUND_FAILED' };
  }
  return { dbStatus: 'processing', trackingStatus: 'REFUND_PROCESSING' };
}

async function initiateCashfreeGatewayRefund({ orderId, refundAmount, refundId, reason }) {
  if (!CASHFREE_APP_ID || !CASHFREE_SECRET_KEY) {
    return {
      dbStatus: 'failed',
      trackingStatus: 'REFUND_FAILED',
      gatewayStatus: 'GATEWAY_UNCONFIGURED',
      errorMessage: 'Cashfree gateway credentials not configured on server.',
    };
  }

  try {
    const response = await axios.post(
      `${CASHFREE_BASE_URL}/orders/${encodeURIComponent(orderId)}/refunds`,
      {
        refund_amount: Number(Number(refundAmount).toFixed(2)),
        refund_id: refundId,
        refund_note: String(reason || 'Order cancelled within 10-minute window').slice(0, 240),
        refund_speed: 'STANDARD',
      },
      {
        headers: {
          'x-client-id': CASHFREE_APP_ID,
          'x-client-secret': CASHFREE_SECRET_KEY,
          'x-api-version': CASHFREE_API_VERSION,
          'Content-Type': 'application/json',
        },
        timeout: 20000,
      }
    );

    const data = response.data || {};
    const gwStatus = String(data.refund_status || 'PENDING').toUpperCase();
    const mapped = classifyCashfreeRefundStatus(gwStatus);
    return {
      ...mapped,
      cfRefundId: data.cf_refund_id ? String(data.cf_refund_id) : null,
      refundArn: data.refund_arn ? String(data.refund_arn) : null,
      gatewayStatus: gwStatus,
      raw: data,
    };
  } catch (err) {
    const errData = err.response?.data || {};
    const errMsg = errData.message || err.message || 'Cashfree refund initiation failed';
    if (String(errData.code || '').toLowerCase().includes('already_exists') || err.response?.status === 409) {
      return fetchCashfreeGatewayRefundStatus({ orderId, refundId });
    }
    return {
      dbStatus: 'failed',
      trackingStatus: 'REFUND_FAILED',
      gatewayStatus: errData.code || 'ERROR',
      errorMessage: errMsg,
    };
  }
}

async function fetchCashfreeGatewayRefundStatus({ orderId, refundId }) {
  if (!CASHFREE_APP_ID || !CASHFREE_SECRET_KEY) {
    return { dbStatus: 'processing', trackingStatus: 'REFUND_PROCESSING', gatewayStatus: 'UNKNOWN' };
  }
  try {
    const response = await axios.get(
      `${CASHFREE_BASE_URL}/orders/${encodeURIComponent(orderId)}/refunds/${encodeURIComponent(refundId)}`,
      {
        headers: {
          'x-client-id': CASHFREE_APP_ID,
          'x-client-secret': CASHFREE_SECRET_KEY,
          'x-api-version': CASHFREE_API_VERSION,
        },
        timeout: 15000,
      }
    );
    const data = response.data || {};
    const gwStatus = String(data.refund_status || 'PENDING').toUpperCase();
    const mapped = classifyCashfreeRefundStatus(gwStatus);
    return {
      ...mapped,
      cfRefundId: data.cf_refund_id ? String(data.cf_refund_id) : null,
      refundArn: data.refund_arn ? String(data.refund_arn) : null,
      gatewayStatus: gwStatus,
      statusDescription: data.status_description || null,
      raw: data,
    };
  } catch (err) {
    const errData = err.response?.data || {};
    return {
      dbStatus: 'processing',
      trackingStatus: 'REFUND_PROCESSING',
      gatewayStatus: errData.code || 'PENDING_CHECK',
      errorMessage: errData.message || err.message,
    };
  }
}

async function syncOrInitiateExistingGatewayRefund({ refundRow, actor = 'system', allowInitiate = false }) {
  let gwResult;
  if (refundRow.gateway_refund_id || ['processing', 'completed'].includes(String(refundRow.status).toLowerCase())) {
    gwResult = await fetchCashfreeGatewayRefundStatus({
      orderId: refundRow.order_id,
      refundId: refundRow.id,
    });
  } else if (allowInitiate) {
    gwResult = await initiateCashfreeGatewayRefund({
      orderId: refundRow.order_id,
      refundAmount: Number(refundRow.refund_amount),
      refundId: refundRow.id,
      reason: refundRow.reason,
    });
  } else {
    return { ...refundRow, tracking_status: normalizeRefundTrackingStatus(refundRow) };
  }

  const nextStatus = gwResult.dbStatus;
  const finalRef = gwResult.refundArn || gwResult.cfRefundId || refundRow.transaction_reference || null;
  const completedAt = nextStatus === 'completed' ? refundRow.completed_at || new Date().toISOString() : refundRow.completed_at;
  const nextAudit = appendRefundAuditEntry(refundRow.audit_trail, {
    actor,
    fromStatus: normalizeRefundTrackingStatus(refundRow),
    toStatus: gwResult.trackingStatus,
    gatewayStatus: gwResult.gatewayStatus,
    note: gwResult.errorMessage || gwResult.statusDescription || `Cashfree status: ${gwResult.gatewayStatus}`,
  });

  const updated = await safeUpdateRefund(refundRow.id, {
    status: nextStatus,
    transaction_reference: finalRef,
    gateway_refund_id: gwResult.cfRefundId || refundRow.gateway_refund_id,
    refund_arn: gwResult.refundArn || refundRow.refund_arn,
    gateway_status: gwResult.gatewayStatus,
    admin_notes: gwResult.errorMessage || refundRow.admin_notes,
    completed_at: completedAt,
    audit_trail: nextAudit,
    updated_at: new Date().toISOString(),
  });

  if (nextStatus === 'completed') {
    const nextPayStatus = await resolveRefundedOrderPaymentStatus(refundRow.order_id);
    await safeUpdateOrderRecord(refundRow.order_id, {
      payment_status: nextPayStatus,
      updated_at: new Date().toISOString(),
    });
  }

  return { ...updated, tracking_status: normalizeRefundTrackingStatus(updated) };
}

async function processCancellationRefundForOrder({ order, reason, actor = 'customer' }) {
  const orderId = String(order.id);
  const existingInFlight = inFlightOrderRefunds.get(orderId);
  if (existingInFlight) {
    return existingInFlight;
  }

  const job = _runCancellationRefundForOrder({ order, reason, actor });
  inFlightOrderRefunds.set(orderId, job);
  try {
    return await job;
  } finally {
    if (inFlightOrderRefunds.get(orderId) === job) {
      inFlightOrderRefunds.delete(orderId);
    }
  }
}

async function _runCancellationRefundForOrder({ order, reason, actor = 'customer' }) {
  const orderId = String(order.id);
  const [{ data: orderItems }, { data: existingRefunds }, { data: walletRefundTxs }] = await Promise.all([
    supabase.from('order_items').select('*').eq('order_id', orderId),
    supabase.from('refunds').select('*').eq('order_id', orderId).order('created_at', { ascending: false }),
    supabase.from('wallet_transactions').select('*').eq('type', 'refund').order('created_at', { ascending: false }).limit(1000),
  ]);

  const refundsList = existingRefunds || [];
  const activeGatewayRefund = refundsList.find((r) =>
    ['processing', 'pending', 'approved'].includes(String(r.status).toLowerCase())
  );

  const stats = computeOrderFinancialRefundStats({
    order,
    orderItems: orderItems || [],
    allRefunds: refundsList.filter((r) => !activeGatewayRefund || r.id !== activeGatewayRefund.id),
    walletRefundTxs: walletRefundTxs || [],
  });

  const pmUpper = String(order.payment_method || 'COD').toUpperCase();
  const localPayStatus = String(order.payment_status || 'pending').toLowerCase();

  if (localPayStatus === 'refunded' || stats.eligibleRefundable <= 0.001) {
    const latestDone = refundsList.find((r) => String(r.status).toLowerCase() === 'completed') || refundsList[0] || null;
    return {
      refund: latestDone ? { ...latestDone, tracking_status: 'REFUND_SUCCESS' } : null,
      refundStatus: 'REFUND_SUCCESS',
      noRefundRequired: false,
      alreadyProcessed: true,
    };
  }

  if (pmUpper === 'WALLET') {
    if (localPayStatus !== 'paid') {
      return { refund: null, refundStatus: 'NONE', noRefundRequired: true };
    }
    const refId = activeGatewayRefund?.id || `REF_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
    const walletRes = await executeWalletRefundCredit({
      userId: order.user_id,
      orderId,
      amount: stats.eligibleRefundable,
      refundId: refId,
      reason: reason || 'Order cancelled within 10-minute window',
    });

    const trail = appendRefundAuditEntry(activeGatewayRefund?.audit_trail, {
      actor,
      fromStatus: activeGatewayRefund ? normalizeRefundTrackingStatus(activeGatewayRefund) : 'NEW',
      toStatus: 'REFUND_SUCCESS',
      gatewayStatus: 'WALLET_CREDITED',
      note: 'Refund credited to original Sabzee Wallet source',
    });

    const refundRow = activeGatewayRefund
      ? await safeUpdateRefund(activeGatewayRefund.id, {
          status: 'completed',
          mode: 'wallet',
          transaction_reference: walletRes.transaction?.id || refId,
          wallet_transaction_id: walletRes.transaction?.id || null,
          gateway_status: 'SUCCESS',
          completed_at: new Date().toISOString(),
          audit_trail: trail,
          updated_at: new Date().toISOString(),
        })
      : await safeInsertRefundRecord({
          id: refId,
          order_id: orderId,
          user_id: order.user_id,
          customer_name: order.customer_name || 'Customer',
          customer_phone: order.customer_phone || order.user_id,
          original_order_amount: stats.originalOrderTotal,
          refund_amount: stats.eligibleRefundable,
          reason: reason || 'Customer cancelled within 10-minute window',
          status: 'completed',
          mode: 'wallet',
          payment_method: 'WALLET',
          transaction_reference: walletRes.transaction?.id || refId,
          gateway_status: 'SUCCESS',
          wallet_transaction_id: walletRes.transaction?.id || null,
          processed_by: actor,
          completed_at: new Date().toISOString(),
          audit_trail: trail,
        });

    await safeUpdateOrderRecord(orderId, {
      payment_status: 'refunded',
      updated_at: new Date().toISOString(),
    });

    return {
      refund: { ...refundRow, tracking_status: 'REFUND_SUCCESS' },
      refundStatus: 'REFUND_SUCCESS',
      noRefundRequired: false,
    };
  }

  if (pmUpper === 'COD' && localPayStatus !== 'paid') {
    return {
      refund: null,
      refundStatus: 'NONE',
      noRefundRequired: true,
      message: 'Order cancelled cleanly. No online payment refund is required for Cash on Delivery.',
    };
  }

  let gatewayOrderStatus = localPayStatus === 'paid' ? 'PAID' : 'ACTIVE';
  let gatewayPaidAmount = stats.eligibleRefundable;
  if (CASHFREE_APP_ID && CASHFREE_SECRET_KEY) {
    try {
      const cfRes = await axios.get(`${CASHFREE_BASE_URL}/orders/${encodeURIComponent(orderId)}`, {
        headers: {
          'x-client-id': CASHFREE_APP_ID,
          'x-client-secret': CASHFREE_SECRET_KEY,
          'x-api-version': CASHFREE_API_VERSION,
        },
        timeout: 15000,
      });
      const gwData = cfRes.data || {};
      gatewayOrderStatus = String(gwData.order_status || gatewayOrderStatus).toUpperCase();
      if (gwData.order_amount && Number(gwData.order_amount) > 0) {
        gatewayPaidAmount = Math.min(Number(gwData.order_amount), stats.eligibleRefundable);
      }
    } catch (cfErr) {
      console.warn(`[Cancel Refund] Cashfree status check warning for ${orderId}:`, cfErr.message);
    }
  }

  if (['FAILED', 'CANCELLED', 'TERMINATED', 'EXPIRED'].includes(gatewayOrderStatus)) {
    await safeUpdateOrderRecord(orderId, {
      payment_status: gatewayOrderStatus.toLowerCase(),
      updated_at: new Date().toISOString(),
    });
    return {
      refund: null,
      refundStatus: 'NONE',
      noRefundRequired: true,
      gatewayOrderStatus,
      message: `Order cancelled. Payment status was ${gatewayOrderStatus}, so no refund was required.`,
    };
  }

  if (gatewayOrderStatus !== 'PAID') {
    return {
      refund: activeGatewayRefund
        ? { ...activeGatewayRefund, tracking_status: normalizeRefundTrackingStatus(activeGatewayRefund) }
        : null,
      refundStatus: 'REFUND_PENDING',
      awaitingPaymentReconciliation: true,
      gatewayOrderStatus,
      message: 'Order cancelled. Payment confirmation is still pending on gateway; if debited, an automatic original-source refund will trigger on reconciliation.',
    };
  }

  if (localPayStatus !== 'paid') {
    await safeUpdateOrderRecord(orderId, {
      payment_status: 'paid',
      updated_at: new Date().toISOString(),
    });
  }

  if (activeGatewayRefund && String(activeGatewayRefund.status).toLowerCase() === 'processing') {
    const synced = await syncOrInitiateExistingGatewayRefund({
      refundRow: activeGatewayRefund,
      actor,
      allowInitiate: false,
    });
    return {
      refund: synced,
      refundStatus: synced.tracking_status,
      noRefundRequired: false,
    };
  }

  const refundId = activeGatewayRefund?.id || `REF_${Date.now()}_${Math.floor(Math.random() * 1000)}`;
  const initTrail = appendRefundAuditEntry(activeGatewayRefund?.audit_trail, {
    actor,
    fromStatus: 'NEW',
    toStatus: 'REFUND_PENDING',
    gatewayStatus: 'INITIATING',
    note: `Initiating original-source ${pmUpper} refund via Cashfree`,
  });

  const refundRecord = activeGatewayRefund
    ? activeGatewayRefund
    : await safeInsertRefundRecord({
        id: refundId,
        order_id: orderId,
        user_id: order.user_id,
        customer_name: order.customer_name || 'Customer',
        customer_phone: order.customer_phone || order.user_id,
        original_order_amount: stats.originalOrderTotal,
        refund_amount: Number(gatewayPaidAmount.toFixed(2)),
        reason: reason || 'Customer cancelled within 10-minute window',
        status: 'pending',
        mode: 'gateway',
        payment_method: order.payment_method || 'UPI',
        gateway_status: 'INITIATING',
        processed_by: actor,
        audit_trail: initTrail,
      });

  const gwRefund = await initiateCashfreeGatewayRefund({
    orderId,
    refundAmount: Number(gatewayPaidAmount.toFixed(2)),
    refundId: refundRecord.id,
    reason: reason || 'Order cancelled within 10-minute window',
  });

  const finalRef = gwRefund.refundArn || gwRefund.cfRefundId || null;
  const doneTrail = appendRefundAuditEntry(refundRecord.audit_trail, {
    actor,
    fromStatus: 'REFUND_PENDING',
    toStatus: gwRefund.trackingStatus,
    gatewayStatus: gwRefund.gatewayStatus,
    note: gwRefund.errorMessage || `Gateway refund response: ${gwRefund.gatewayStatus}`,
  });

  const updatedRefund = await safeUpdateRefund(refundRecord.id, {
    status: gwRefund.dbStatus,
    refund_amount: Number(gatewayPaidAmount.toFixed(2)),
    transaction_reference: finalRef,
    gateway_refund_id: gwRefund.cfRefundId || null,
    refund_arn: gwRefund.refundArn || null,
    gateway_status: gwRefund.gatewayStatus,
    admin_notes: gwRefund.errorMessage || null,
    completed_at: gwRefund.dbStatus === 'completed' ? new Date().toISOString() : null,
    audit_trail: doneTrail,
    updated_at: new Date().toISOString(),
  });

  if (gwRefund.dbStatus === 'completed') {
    const nextPayStatus = await resolveRefundedOrderPaymentStatus(orderId);
    await safeUpdateOrderRecord(orderId, {
      payment_status: nextPayStatus,
      updated_at: new Date().toISOString(),
    });
  }

  return {
    refund: { ...updatedRefund, tracking_status: gwRefund.trackingStatus },
    refundStatus: gwRefund.trackingStatus,
    noRefundRequired: false,
    errorMessage: gwRefund.errorMessage,
  };
}

app.post('/api/orders/:orderId/cancel', async (req, res) => {
  const orderId = String(req.params.orderId || '').trim();
  const userId = String(req.body.userId || '').trim();
  const reason = String(req.body.reason || 'Cancelled by customer within 10-minute window').trim();

  if (!orderId) {
    return res.status(400).json({ error: 'Order ID is required.' });
  }
  if (inFlightOrderCancellations.has(orderId)) {
    return res.status(409).json({ error: 'Cancellation is already in progress for this order.' });
  }

  inFlightOrderCancellations.add(orderId);
  try {
    const { data: order, error: ordErr } = await supabase
      .from('orders')
      .select('*')
      .eq('id', orderId)
      .maybeSingle();

    if (ordErr) throw ordErr;
    if (!order) {
      return res.status(404).json({ error: `Order #${orderId} not found.` });
    }

    let caller;
    try {
      caller = await resolveOptionalCallerAuth(req);
    } catch (authErr) {
      return res.status(authErr.statusCode || 401).json({ error: authErr.message });
    }
    const isVerifiedAdminCaller = caller.isAdmin;
    const effectiveUserId = caller.authenticated && !isVerifiedAdminCaller && caller.last10
      ? (userId && !isCallerOwnerOfIdentifier(caller, userId)
          ? (() => { return null; })()
          : (userId || caller.phone))
      : userId;

    if (caller.authenticated && !isVerifiedAdminCaller && userId && effectiveUserId === null) {
      return res.status(403).json({ error: 'Token does not match requested userId.' });
    }

    if (!effectiveUserId && !isVerifiedAdminCaller) {
      return res.status(401).json({ error: 'Customer userId or authorization is required to cancel an order.' });
    }

    if (effectiveUserId && !isVerifiedAdminCaller) {
      const reqDigits = normalizePhone(effectiveUserId).slice(-10);
      const ordUserDigits = normalizePhone(order.user_id).slice(-10);
      const ordPhoneDigits = normalizePhone(order.customer_phone).slice(-10);
      if (
        (!reqDigits || (ordUserDigits !== reqDigits && ordPhoneDigits !== reqDigits)) &&
        String(order.user_id) !== effectiveUserId
      ) {
        return res.status(403).json({ error: 'You are not authorized to cancel this order.' });
      }
    }

    if (isOrderCancelledStatus(order)) {
      const result = await processCancellationRefundForOrder({
        order,
        reason,
        actor: userId || 'customer',
      });
      return res.json({
        success: true,
        alreadyCancelled: true,
        order,
        ...result,
      });
    }

    const currentStatus = String(order.order_status || order.status || 'placed').toLowerCase();
    if (['delivered', 'returned', 'rejected'].includes(currentStatus)) {
      return res.status(400).json({
        error: `Order #${orderId} is already "${currentStatus}" and cannot be cancelled.`,
      });
    }

    const createdMs = new Date(order.created_at).getTime();
    const elapsedMs = Number.isFinite(createdMs) ? Math.max(0, Date.now() - createdMs) : CANCELLATION_WINDOW_MS + 1;
    if (elapsedMs > CANCELLATION_WINDOW_MS) {
      return res.status(400).json({
        error: 'The 10-minute cancellation window has expired for this order.',
        windowExpired: true,
        elapsedSeconds: Math.floor(elapsedMs / 1000),
      });
    }

    if (order.rider_id) {
      try {
        const { data: rData } = await supabase
          .from('delivery_partners')
          .select('active_orders_count')
          .eq('id', order.rider_id)
          .maybeSingle();
        if (rData) {
          const nextCount = Math.max(0, (rData.active_orders_count || 1) - 1);
          await supabase
            .from('delivery_partners')
            .update({ active_orders_count: nextCount, status: nextCount === 0 ? 'available' : 'on_delivery' })
            .eq('id', order.rider_id);
        }
      } catch (_) {}
    }

    const updatedOrder = await safeUpdateOrderRecord(orderId, {
      order_status: 'cancelled',
      cancelled_at: new Date().toISOString(),
      cancellation_reason: reason,
      updated_at: new Date().toISOString(),
    });

    await restoreOrderStock(orderId);

    const refundOutcome = await processCancellationRefundForOrder({
      order: updatedOrder || { ...order, order_status: 'cancelled', status: 'cancelled' },
      reason,
      actor: userId || 'customer',
    });

    const messaging = getFcmMessaging();
    const custUser = await findWalletUser(order.user_id);
    if (messaging && custUser?.fcm_token) {
      const fcmBody =
        refundOutcome.refundStatus === 'REFUND_SUCCESS'
          ? `Order #${orderId} cancelled. Refund of ₹${refundOutcome.refund?.refund_amount || order.total} confirmed to your original payment source.`
          : refundOutcome.refundStatus === 'REFUND_PROCESSING'
            ? `Order #${orderId} cancelled. Your original-source refund is being processed.`
            : `Your order #${orderId} has been cancelled.`;
      messaging
        .send({
          token: custUser.fcm_token,
          notification: { title: 'Order Cancelled ❌', body: fcmBody },
          data: { screen: 'orders', orderId },
        })
        .catch(() => {});
    }

    return res.json({
      success: true,
      alreadyCancelled: false,
      order: updatedOrder || order,
      ...refundOutcome,
    });
  } catch (err) {
    console.error('[Customer Cancel Order Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to cancel order.' });
  } finally {
    inFlightOrderCancellations.delete(orderId);
  }
});

app.get('/api/orders/:orderId/refund-status', async (req, res) => {
  try {
    let caller;
    try {
      caller = await resolveOptionalCallerAuth(req);
    } catch (authErr) {
      return res.status(authErr.statusCode || 401).json({ error: authErr.message });
    }
    const orderId = String(req.params.orderId || '').trim();
    const { data: order, error: ordErr } = await supabase
      .from('orders')
      .select('*')
      .eq('id', orderId)
      .maybeSingle();
    if (ordErr) throw ordErr;
    if (!order) return res.status(404).json({ error: 'Order not found.' });

    if (
      caller.authenticated &&
      !caller.isAdmin &&
      !isCallerOwnerOfIdentifier(caller, order.user_id) &&
      !isCallerOwnerOfIdentifier(caller, order.customer_phone)
    ) {
      return res.status(403).json({ error: 'You are not authorized to inspect this order.' });
    }

    const { data: refunds } = await supabase
      .from('refunds')
      .select('*')
      .eq('order_id', orderId)
      .order('created_at', { ascending: false });

    let latestRefund = (refunds || [])[0] || null;

    if (isOrderCancelledStatus(order)) {
      if (!latestRefund && String(order.payment_method || '').toUpperCase() !== 'COD') {
        const reconciled = await processCancellationRefundForOrder({
          order,
          reason: order.cancellation_reason || 'Cancelled order reconciliation',
          actor: 'reconcile_status',
        });
        latestRefund = reconciled.refund;
      } else if (
        latestRefund &&
        String(latestRefund.mode).toLowerCase() === 'gateway' &&
        String(latestRefund.status).toLowerCase() === 'processing'
      ) {
        latestRefund = await syncOrInitiateExistingGatewayRefund({
          refundRow: latestRefund,
          actor: 'customer_refresh',
          allowInitiate: false,
        });
      }
    }

    const { data: refreshedOrder } = await supabase.from('orders').select('*').eq('id', orderId).maybeSingle();
    return res.json({
      success: true,
      order: refreshedOrder || order,
      refund: latestRefund ? { ...latestRefund, tracking_status: normalizeRefundTrackingStatus(latestRefund) } : null,
      refundStatus: latestRefund
        ? normalizeRefundTrackingStatus(latestRefund)
        : isOrderCancelledStatus(order) &&
            String(order.payment_method || '').toUpperCase() !== 'COD' &&
            String(order.payment_status || '').toLowerCase() === 'pending'
          ? 'REFUND_PENDING'
          : 'NONE',
      refundReference: latestRefund?.transaction_reference || latestRefund?.refund_arn || latestRefund?.gateway_refund_id || null,
    });
  } catch (err) {
    console.error('[Refund Status Lookup Error]:', err);
    return res.status(500).json({ error: err.message || 'Failed to check refund status.' });
  }
});

// -------------------------------------------------------------
// Cashfree Payment Gateway Integration
// -------------------------------------------------------------
const CASHFREE_APP_ID = process.env.CASHFREE_APP_ID;
const CASHFREE_SECRET_KEY = process.env.CASHFREE_SECRET_KEY;
const CASHFREE_ENV = (process.env.CASHFREE_ENV || 'SANDBOX').toUpperCase();
const CASHFREE_API_VERSION = process.env.CASHFREE_API_VERSION || '2023-08-01';

const CASHFREE_BASE_URL =
  CASHFREE_ENV === 'PRODUCTION'
    ? 'https://api.cashfree.com/pg'
    : 'https://sandbox.cashfree.com/pg';

/**
 * POST /api/cashfree/create-order
 * Request body: { orderId, orderAmount, customerId, customerPhone, customerName, customerEmail }
 * Returns: { success: true, paymentSessionId, orderId, cfOrderId, environment }
 */
app.post('/api/cashfree/create-order', async (req, res) => {
  try {
    let caller;
    try {
      caller = await resolveOptionalCallerAuth(req);
    } catch (authErr) {
      return res.status(authErr.statusCode || 401).json({ error: authErr.message });
    }
    const { orderId, orderAmount, customerId, customerPhone, customerName, customerEmail } = req.body;

    if (!orderId || !orderAmount || !customerPhone) {
      return res.status(400).json({
        error: 'Missing required fields: orderId, orderAmount, and customerPhone are required.',
      });
    }
    if (caller.authenticated && !caller.isAdmin && !isCallerOwnerOfIdentifier(caller, customerPhone)) {
      return res.status(403).json({ error: 'Customer phone does not match authenticated session.' });
    }

    if (!CASHFREE_APP_ID || !CASHFREE_SECRET_KEY) {
      return res.status(500).json({
        error: 'Cashfree credentials (CASHFREE_APP_ID, CASHFREE_SECRET_KEY) are not configured in backend/.env',
      });
    }

    const cleanPhone = normalizePhone(customerPhone).slice(-10);
    const parsedAmount = Number(orderAmount);
    if (!Number.isFinite(parsedAmount) || parsedAmount <= 0) {
      return res.status(400).json({ error: 'Valid positive orderAmount is required.' });
    }
    const amountVal = Number(parsedAmount.toFixed(2));

    const host = req.get('host') || '';
    const isLocalHost = /^localhost(?::|$)|^127\.0\.0\.1(?::|$)/i.test(host);
    const detectedScheme = isLocalHost ? req.protocol : 'https';
    const publicBaseUrl = (
      process.env.WEBHOOK_BASE_URL ||
      process.env.BACKEND_PUBLIC_URL ||
      `${detectedScheme}://${host}`
    ).replace(/\/+$/, '');
    const orderMeta = {
      return_url: `https://sabzeewala.com/payment-status?order_id=${orderId}`,
    };
    if (publicBaseUrl.startsWith('https://')) {
      orderMeta.notify_url = `${publicBaseUrl}/api/cashfree/webhook`;
    }
    const payload = {
      order_id: String(orderId),
      order_amount: amountVal,
      order_currency: 'INR',
      customer_details: {
        customer_id: String(customerId || cleanPhone || `CUST_${Date.now()}`),
        customer_phone: cleanPhone,
        customer_name: customerName || 'Customer',
        customer_email: customerEmail || 'customer@sabzeewala.com',
      },
      order_meta: orderMeta,
    };

    console.log(`[Cashfree] Creating order in ${CASHFREE_ENV} mode:`, payload);

    const response = await axios.post(`${CASHFREE_BASE_URL}/orders`, payload, {
      headers: {
        'x-client-id': CASHFREE_APP_ID,
        'x-client-secret': CASHFREE_SECRET_KEY,
        'x-api-version': CASHFREE_API_VERSION,
        'Content-Type': 'application/json',
      },
    });

    const data = response.data || {};
    console.log(`[Cashfree] Order created successfully: ${data.order_id}, session: ${data.payment_session_id}`);

    return res.json({
      success: true,
      paymentSessionId: data.payment_session_id,
      orderId: data.order_id,
      cfOrderId: data.cf_order_id,
      environment: CASHFREE_ENV,
    });
  } catch (error) {
    const errData = error.response?.data || {};
    console.error('[Cashfree Create Order Error]:', errData || error.message);
    return res.status(error.response?.status || 500).json({
      error: errData.message || error.message || 'Failed to create Cashfree order',
      details: errData,
    });
  }
});

/**
 * Build deduplicated phone/ID variants (raw, digits, 10-digit, 91+10, +91+10) for Supabase lookups
 */
function buildWalletUserCandidates(userId) {
  const raw = String(userId || '').trim();
  if (!raw) {
    return { raw: '', digits: '', last10: '', candidates: [], isUuid: false };
  }
  const digits = raw.replace(/\D/g, '');
  const last10 = digits.length >= 10 ? digits.slice(-10) : digits;
  const phone91 = last10.length === 10 ? `91${last10}` : '';
  const plus91 = last10.length === 10 ? `+91${last10}` : '';
  const candidates = Array.from(new Set([raw, digits, last10, phone91, plus91].filter(Boolean)));
  const isUuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(raw);
  return { raw, digits, last10, phone91, plus91, candidates, isUuid };
}

/**
 * Safely find a user row across UUID, 10-digit, and 91-prefixed formats without PostgREST .or()/.maybeSingle() errors
 */
async function findWalletUser(userId) {
  const { raw, candidates, isUuid } = buildWalletUserCandidates(userId);
  if (!candidates.length) return null;

  const selectCols = 'id, wallet_balance, fcm_token, full_name, mobile';

  // 1. Exact ID match first (skip non-UUID candidates safely if id column is uuid)
  try {
    const idQuery = isUuid
      ? supabase.from('users').select(selectCols).eq('id', raw).limit(1)
      : supabase.from('users').select(selectCols).in('id', candidates).limit(1);
    const { data: idRows, error: idErr } = await idQuery;
    if (!idErr && Array.isArray(idRows) && idRows.length > 0) {
      return idRows[0];
    }
  } catch (err) {
    console.warn('[Wallet] ID lookup fallback:', err.message);
  }

  // 2. Mobile match across all normalized phone variants
  try {
    const { data: mobileRows, error: mobileErr } = await supabase
      .from('users')
      .select(selectCols)
      .in('mobile', candidates)
      .limit(1);
    if (!mobileErr && Array.isArray(mobileRows) && mobileRows.length > 0) {
      return mobileRows[0];
    }
    if (mobileErr) {
      console.warn('[Wallet] Mobile lookup warning:', mobileErr.message);
    }
  } catch (err) {
    console.warn('[Wallet] Mobile lookup error:', err.message);
  }

  return null;
}

/**
 * Safely credit a user's wallet in Supabase and record transaction (Idempotent)
 */
async function creditUserWallet({ userId, amount, orderId, description, customerName, customerPhone }) {
  const numericAmount = Number(amount);
  if (!userId || !Number.isFinite(numericAmount) || numericAmount <= 0) {
    throw new Error('Invalid userId or amount');
  }

  return withUserWalletLock(customerPhone || userId, async () => {
    const primaryLookup = await findWalletUser(userId);
    const existingUser = primaryLookup || (customerPhone ? await findWalletUser(customerPhone) : null);

    // 1. Check idempotency: If this orderId was already credited as deposit, skip duplicate
    if (orderId) {
      const { data: existingTxRows, error: idempErr } = await supabase
        .from('wallet_transactions')
        .select('id, amount, description')
        .eq('type', 'deposit')
        .ilike('description', `%${orderId}%`)
        .limit(20);

      if (idempErr) {
        console.warn('[Wallet] Idempotency lookup warning:', idempErr.message);
      }

      const escapedId = String(orderId).replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
      const idRegex = new RegExp(`(?:^|[^A-Za-z0-9_])${escapedId}(?:$|[^A-Za-z0-9_])`);
      const existingTx = Array.isArray(existingTxRows)
        ? existingTxRows.find((tx) => idRegex.test(String(tx.description || '')))
        : null;
      if (existingTx) {
        console.log(`[Wallet] Order ${orderId} already credited (Tx: ${existingTx.id}). Skipping duplicate credit.`);
        return {
          alreadyProcessed: true,
          newBalance: Number(existingUser?.wallet_balance || 0),
          amountCredited: Number(existingTx.amount || numericAmount),
        };
      }
    }

    // 2. Atomically adjust existing user OR create missing user row cleanly
    let nextBalance = numericAmount;
    let targetId = existingUser?.id || null;

    if (existingUser) {
      const atomicRes = await adjustUserWalletBalanceAtomic(existingUser.id, numericAmount);
      nextBalance = atomicRes.nextBalance;
      targetId = existingUser.id;
    } else {
      const { raw, last10, isUuid } = buildWalletUserCandidates(customerPhone || userId);
      const mobileVal = last10 || raw;
      const candidateId = isUuid ? raw : (last10 || raw);
      const newUserPayload = {
        id: candidateId,
        mobile: mobileVal,
        full_name: customerName || 'Sabzee Customer',
        wallet_balance: numericAmount,
        status: 'active',
      };

      const { data: upsertedRows, error: upsertErr } = await supabase
        .from('users')
        .upsert(newUserPayload, { onConflict: 'id' })
        .select('id, wallet_balance');

      if (!upsertErr && upsertedRows && upsertedRows.length > 0) {
        targetId = upsertedRows[0].id;
        nextBalance = Number(upsertedRows[0].wallet_balance ?? numericAmount);
      } else {
        // Fallback if users.id is DB-generated UUID
        const { data: insertedRows, error: insertErr } = await supabase
          .from('users')
          .insert({
            mobile: mobileVal,
            full_name: customerName || 'Sabzee Customer',
            wallet_balance: numericAmount,
            status: 'active',
          })
          .select('id, wallet_balance');

        if (insertErr || !insertedRows || insertedRows.length === 0) {
          const reason = insertErr?.message || upsertErr?.message || 'Could not create wallet user record';
          console.error('[Wallet] Create user error:', reason);
          throw new Error(`Failed to create user wallet record: ${reason}`);
        }
        targetId = insertedRows[0].id;
        nextBalance = Number(insertedRows[0].wallet_balance ?? numericAmount);
      }
    }

    // 3. Insert log into wallet_transactions
    const txDesc = description || `Added cash to wallet via Cashfree (${orderId || 'direct'})`;
    const { data: txRow, error: txErr } = await supabase
      .from('wallet_transactions')
      .insert({
        user_id: targetId,
        amount: numericAmount,
        type: 'deposit',
        description: txDesc,
        status: 'completed',
      })
      .select()
      .maybeSingle();

    if (txErr) {
      console.error('[Wallet] Insert transaction record error:', txErr.message);
    }

    // 4. Send real-time Push Notification via FCM if token is present
    const walletMessaging = getFcmMessaging();
    if (walletMessaging && existingUser?.fcm_token) {
      try {
        await walletMessaging.send({
          token: existingUser.fcm_token,
          notification: {
            title: 'Wallet Recharged! 💰',
            body: `₹${numericAmount.toFixed(0)} has been successfully credited to your Sabzee Wallet.`,
          },
          data: {
            screen: 'wallet',
            orderId: String(orderId || ''),
          },
          android: {
            priority: 'high',
            notification: {
              channelId: 'sabzee_orders_channel',
              sound: 'default',
            },
          },
        });
        console.log(`[Wallet] Push notification sent to ${targetId}`);
      } catch (fcmErr) {
        if (isInvalidFcmTokenError(fcmErr)) {
          await cleanInvalidFcmTokens([existingUser.fcm_token]);
        }
        console.warn('[Wallet] FCM notification warning:', fcmErr.message);
      }
    }

    return {
      alreadyProcessed: false,
      newBalance: nextBalance,
      amountCredited: numericAmount,
      userId: targetId,
      transaction: txRow,
    };
  });
}

/**
 * POST /api/wallet/create-order
 * Initiates a Cashfree payment order specifically for Wallet Top-up
 */
app.post('/api/wallet/create-order', async (req, res) => {
  try {
    let caller;
    try {
      caller = await resolveOptionalCallerAuth(req);
    } catch (authErr) {
      return res.status(authErr.statusCode || 401).json({ error: authErr.message });
    }
    const { userId, amount, customerPhone, customerName, customerEmail } = req.body;

    const parsedAmount = Number(amount);
    if (!Number.isFinite(parsedAmount) || parsedAmount < 100) {
      return res.status(400).json({ error: 'Minimum wallet recharge amount is ₹100.' });
    }

    const phone = customerPhone || userId;
    if (!phone) {
      return res.status(400).json({ error: 'Customer phone or userId is required.' });
    }
    if (caller.authenticated && !caller.isAdmin && !isCallerOwnerOfIdentifier(caller, phone)) {
      return res.status(403).json({ error: 'You cannot initiate wallet recharge for another user.' });
    }

    if (!CASHFREE_APP_ID || !CASHFREE_SECRET_KEY) {
      return res.status(500).json({
        error: 'Cashfree credentials (CASHFREE_APP_ID, CASHFREE_SECRET_KEY) are not configured in backend/.env',
      });
    }

    const cleanPhone = normalizePhone(phone).slice(-10);
    const amountVal = Number(parseFloat(amount).toFixed(2));
    const orderId = `WLT_${Date.now()}_${Math.floor(100 + Math.random() * 900)}`;

    const orderMeta = {
      return_url: `https://sabzeewala.com/payment-status?order_id=${orderId}`,
    };
    const host = req.get('host') || '';
    const isLocalHost = /^localhost(?::|$)|^127\.0\.0\.1(?::|$)/i.test(host);
    const detectedScheme = isLocalHost ? req.protocol : 'https';
    const webhookBase = (
      process.env.WEBHOOK_BASE_URL ||
      process.env.BACKEND_PUBLIC_URL ||
      `${detectedScheme}://${host}`
    ).replace(/\/+$/, '');
    if (webhookBase && webhookBase.startsWith('https://')) {
      orderMeta.notify_url = `${webhookBase}/api/cashfree/webhook`;
    }

    const payload = {
      order_id: orderId,
      order_amount: amountVal,
      order_currency: 'INR',
      customer_details: {
        customer_id: `CUST_${cleanPhone}`,
        customer_phone: cleanPhone,
        customer_name: customerName || 'Sabzee Customer',
        customer_email: customerEmail || 'customer@sabzeewala.com',
      },
      order_meta: orderMeta,
      order_tags: {
        type: 'wallet_topup',
        user_id: String(userId || phone),
      },
    };

    console.log(`[Wallet] Creating top-up order in ${CASHFREE_ENV} mode:`, payload);

    const response = await axios.post(`${CASHFREE_BASE_URL}/orders`, payload, {
      headers: {
        'x-client-id': CASHFREE_APP_ID,
        'x-client-secret': CASHFREE_SECRET_KEY,
        'x-api-version': CASHFREE_API_VERSION,
        'Content-Type': 'application/json',
      },
    });

    const data = response.data || {};
    console.log(`[Wallet] Top-up order created: ${data.order_id}, session: ${data.payment_session_id}`);

    return res.json({
      success: true,
      orderId: data.order_id || orderId,
      paymentSessionId: data.payment_session_id,
      amount: amountVal,
      environment: CASHFREE_ENV,
    });
  } catch (error) {
    const errData = error.response?.data || {};
    console.error('[Wallet Create Order Error]:', errData || error.message);
    return res.status(error.response?.status || 500).json({
      error: errData.message || error.message || 'Failed to create wallet top-up order',
      details: errData,
    });
  }
});

/**
 * POST /api/wallet/verify-order
 * Verifies with Cashfree whether a top-up was PAID and securely credits wallet balance in Supabase
 */
app.post('/api/wallet/verify-order', async (req, res) => {
  try {
    let caller;
    try {
      caller = await resolveOptionalCallerAuth(req);
    } catch (authErr) {
      return res.status(authErr.statusCode || 401).json({ error: authErr.message });
    }
    const { orderId, userId } = req.body;

    if (!orderId) {
      return res.status(400).json({ error: 'orderId is required' });
    }
    if (caller.authenticated && !caller.isAdmin && userId && !isCallerOwnerOfIdentifier(caller, userId)) {
      return res.status(403).json({ error: 'Wallet user mismatch.' });
    }

    if (!CASHFREE_APP_ID || !CASHFREE_SECRET_KEY) {
      return res.status(500).json({ error: 'Cashfree credentials not configured' });
    }

    const response = await axios.get(`${CASHFREE_BASE_URL}/orders/${orderId}`, {
      headers: {
        'x-client-id': CASHFREE_APP_ID,
        'x-client-secret': CASHFREE_SECRET_KEY,
        'x-api-version': CASHFREE_API_VERSION,
      },
    });

    const data = response.data || {};
    const isPaid = data.order_status === 'PAID';

    if (!isPaid) {
      return res.status(400).json({
        success: false,
        orderStatus: data.order_status,
        message: `Payment status is ${data.order_status}. Wallet will only be credited for PAID transactions.`,
      });
    }

    const orderAmount = Number(data.order_amount || 0);
    const customerPhone = data.customer_details?.customer_phone;
    const customerName = data.customer_details?.customer_name;
    const targetUser = data.order_tags?.user_id || userId || customerPhone;

    if (!targetUser) {
      return res.status(400).json({ error: 'Unable to identify user for this order.' });
    }

    const result = await creditUserWallet({
      userId: targetUser,
      amount: orderAmount,
      orderId: orderId,
      description: `Added cash to wallet via Cashfree (Order #${orderId})`,
      customerName,
      customerPhone,
    });

    return res.json({
      success: true,
      orderStatus: data.order_status,
      amountAdded: orderAmount,
      newBalance: result.newBalance,
      alreadyProcessed: result.alreadyProcessed,
      message: 'Wallet credited successfully',
    });
  } catch (error) {
    const errData = error.response?.data || {};
    console.error('[Wallet Verify Order Error]:', errData || error.message);
    return res.status(error.response?.status || 500).json({
      error: errData.message || error.message || 'Failed to verify wallet order',
      details: errData,
    });
  }
});

/**
 * GET /api/wallet/balance/:userId
 * Returns latest balance & recent transaction logs for a user
 */
app.get('/api/wallet/balance/:userId', async (req, res) => {
  try {
    let caller;
    try {
      caller = await resolveOptionalCallerAuth(req);
    } catch (authErr) {
      return res.status(authErr.statusCode || 401).json({ error: authErr.message });
    }
    const { userId } = req.params;
    if (caller.authenticated && !caller.isAdmin && !isCallerOwnerOfIdentifier(caller, userId)) {
      return res.status(403).json({ error: 'You are not authorized to inspect this wallet.' });
    }
    const { candidates } = buildWalletUserCandidates(userId);
    const user = await findWalletUser(userId);

    const txUserIds = Array.from(new Set([user?.id, ...candidates].filter(Boolean)));
    let txRows = [];
    if (txUserIds.length > 0) {
      const { data, error: txErr } = await supabase
        .from('wallet_transactions')
        .select('*')
        .in('user_id', txUserIds)
        .order('created_at', { ascending: false })
        .limit(30);
      if (txErr) {
        console.warn('[Wallet] Transactions lookup warning:', txErr.message);
      } else {
        txRows = data || [];
      }
    }

    return res.json({
      success: true,
      balance: Number(user?.wallet_balance || 0),
      transactions: txRows,
    });
  } catch (error) {
    return res.status(500).json({ error: error.message });
  }
});

/**
 * GET /api/cashfree/order-status/:orderId
 * Fetches order payment status directly from Cashfree
 */
app.get('/api/cashfree/order-status/:orderId', async (req, res) => {
  try {
    const { orderId } = req.params;
    if (!orderId) {
      return res.status(400).json({ error: 'Order ID is required' });
    }

    const cfHeaders = {
      'x-client-id': CASHFREE_APP_ID,
      'x-client-secret': CASHFREE_SECRET_KEY,
      'x-api-version': CASHFREE_API_VERSION,
    };
    const encodedOrderId = encodeURIComponent(orderId);
    const [orderRes, paymentsRes] = await Promise.all([
      axios.get(`${CASHFREE_BASE_URL}/orders/${encodedOrderId}`, { headers: cfHeaders }),
      axios
        .get(`${CASHFREE_BASE_URL}/orders/${encodedOrderId}/payments`, { headers: cfHeaders })
        .catch(() => ({ data: [] })),
    ]);

    const data = orderRes.data || {};
    const rawPayments = Array.isArray(paymentsRes.data) ? paymentsRes.data : [];
    const sortedPayments = [...rawPayments].sort((a, b) => {
      const ta = new Date(a?.payment_time || a?.payment_completion_time || 0).getTime() || 0;
      const tb = new Date(b?.payment_time || b?.payment_completion_time || 0).getTime() || 0;
      if (tb !== ta) return tb - ta;
      return String(b?.cf_payment_id || '').localeCompare(String(a?.cf_payment_id || ''));
    });

    const successfulPayment = sortedPayments.find(
      (p) => String(p?.payment_status || '').toUpperCase() === 'SUCCESS'
    );
    const latestPayment = sortedPayments[0] || null;
    const latestPaymentStatus = latestPayment
      ? String(latestPayment.payment_status || '').toUpperCase()
      : null;
    const failureReason =
      latestPayment?.payment_message ||
      latestPayment?.error_details?.error_description ||
      latestPayment?.error_details?.error_reason ||
      null;

    const gwOrderStatus = String(data.order_status || 'ACTIVE').toUpperCase();
    let existingOrder = null;
    if (!(orderId.startsWith('WLT_') || orderId.startsWith('WALLET_'))) {
      try {
        const { data: orderRow } = await supabase
          .from('orders')
          .select('*')
          .eq('id', orderId)
          .maybeSingle();
        existingOrder = orderRow || null;
      } catch (_) {}
    }

    const dbPayStatus = String(existingOrder?.payment_status || '').toLowerCase();
    const isDbPaid = ['paid', 'refunded', 'partially_refunded'].includes(dbPayStatus);
    const isPaid = gwOrderStatus === 'PAID' || Boolean(successfulPayment) || isDbPaid;
    const effectiveOrderStatus = isPaid ? 'PAID' : gwOrderStatus;

    // If paid, update Supabase order or wallet atomically
    if (isPaid) {
      if (orderId.startsWith('WLT_') || orderId.startsWith('WALLET_')) {
        const targetUser = data.order_tags?.user_id || data.customer_details?.customer_phone;
        if (targetUser) {
          try {
            await creditUserWallet({
              userId: targetUser,
              amount: Number(data.order_amount || successfulPayment?.payment_amount || 0),
              orderId,
              description: `Added cash to wallet via Cashfree (Order #${orderId.slice(-8)})`,
            });
          } catch (wErr) {
            console.warn('[Wallet Status Sync Warning]:', wErr.message);
          }
        }
      } else {
        try {
          await transitionPendingOnlineOrderToPaidAndDeductStock(existingOrder, orderId);

          if (existingOrder && isOrderCancelledStatus(existingOrder)) {
            await processCancellationRefundForOrder({
              order: { ...existingOrder, payment_status: 'paid' },
              reason: existingOrder.cancellation_reason || 'Cancelled while payment was pending',
              actor: 'cashfree_status_reconcile',
            });
          }
        } catch (dbErr) {
          console.warn('[Cashfree Status Sync Warning]:', dbErr.message);
        }
      }
    }

    return res.json({
      success: true,
      orderStatus: effectiveOrderStatus,
      isPaid,
      paymentStatus: isPaid ? 'SUCCESS' : latestPaymentStatus,
      failureReason: isPaid ? null : failureReason,
      paymentsCount: sortedPayments.length,
      data: {
        ...data,
        order_status: effectiveOrderStatus,
      },
    });
  } catch (error) {
    const errData = error.response?.data || {};
    console.error('[Cashfree Status Error]:', errData || error.message);
    return res.status(error.response?.status || 500).json({
      error: errData.message || error.message || 'Failed to verify Cashfree order',
      details: errData,
    });
  }
});

/**
 * Verify Cashfree x-webhook-signature using HMAC-SHA256(timestamp + rawBody)
 */
function verifyCashfreeWebhookSignature(req, secretKey = CASHFREE_SECRET_KEY) {
  if (!secretKey) {
    return { valid: false, reason: 'Cashfree secret key is not configured on server' };
  }
  const signature = req.get('x-webhook-signature');
  const timestamp = req.get('x-webhook-timestamp');
  const rawBody = req.rawBody;

  if (!signature || !timestamp || typeof rawBody !== 'string') {
    return { valid: false, reason: 'Missing Cashfree webhook signature headers or raw body' };
  }

  const expected = crypto
    .createHmac('sha256', secretKey)
    .update(`${timestamp}${rawBody}`)
    .digest('base64');

  const sigBuf = Buffer.from(String(signature), 'utf8');
  const expBuf = Buffer.from(expected, 'utf8');
  if (sigBuf.length !== expBuf.length) {
    return { valid: false, reason: 'Invalid webhook signature' };
  }

  return crypto.timingSafeEqual(sigBuf, expBuf)
    ? { valid: true }
    : { valid: false, reason: 'Invalid webhook signature' };
}

/**
 * POST /api/cashfree/webhook
 * Cashfree Server-to-Server Webhook handler (HMAC-SHA256 signature verified)
 */
app.post('/api/cashfree/webhook', async (req, res) => {
  try {
    const sigCheck = verifyCashfreeWebhookSignature(req);
    if (!sigCheck.valid) {
      console.warn('[Cashfree Webhook] Rejected unauthorized request:', sigCheck.reason);
      return res.status(401).json({ error: sigCheck.reason });
    }

    const event = req.body || {};
    console.log('[Cashfree Webhook]:', JSON.stringify(event));

    // Handle refund status webhook updates from Cashfree
    if (event.type === 'REFUND_STATUS_WEBHOOK' || event.data?.refund) {
      const refObj = event.data?.refund || {};
      const rId = refObj.refund_id;
      const orderId = refObj.order_id;
      const gwStatus = String(refObj.refund_status || '').toUpperCase();
      if (rId || orderId) {
        const mapped = classifyCashfreeRefundStatus(gwStatus);
        const query = rId
          ? supabase.from('refunds').select('*').eq('id', rId).maybeSingle()
          : supabase
              .from('refunds')
              .select('*')
              .eq('order_id', orderId)
              .order('created_at', { ascending: false })
              .limit(1)
              .maybeSingle();
        const { data: existingRef } = await query;
        if (existingRef) {
          const isAlreadyCompleted = String(existingRef.status).toLowerCase() === 'completed';
          const effectiveDbStatus = isAlreadyCompleted && mapped.dbStatus !== 'completed' ? 'completed' : mapped.dbStatus;
          const finalRef = refObj.refund_arn || refObj.cf_refund_id || existingRef.transaction_reference;
          const nextAudit = appendRefundAuditEntry(existingRef.audit_trail, {
            actor: 'cashfree_webhook',
            fromStatus: normalizeRefundTrackingStatus(existingRef),
            toStatus: isAlreadyCompleted ? 'REFUND_SUCCESS' : mapped.trackingStatus,
            gatewayStatus: gwStatus,
            note: refObj.status_description || `Cashfree refund webhook: ${gwStatus}`,
          });
          await safeUpdateRefund(existingRef.id, {
            status: effectiveDbStatus,
            transaction_reference: finalRef,
            gateway_refund_id: refObj.cf_refund_id ? String(refObj.cf_refund_id) : existingRef.gateway_refund_id,
            refund_arn: refObj.refund_arn ? String(refObj.refund_arn) : existingRef.refund_arn,
            gateway_status: isAlreadyCompleted ? 'SUCCESS' : gwStatus,
            completed_at: effectiveDbStatus === 'completed' ? existingRef.completed_at || new Date().toISOString() : existingRef.completed_at,
            audit_trail: nextAudit,
            updated_at: new Date().toISOString(),
          });
          if (effectiveDbStatus === 'completed' && existingRef.order_id) {
            const nextPayStatus = await resolveRefundedOrderPaymentStatus(existingRef.order_id);
            await safeUpdateOrderRecord(existingRef.order_id, {
              payment_status: nextPayStatus,
              updated_at: new Date().toISOString(),
            });
          }
        }
      }
      return res.json({ received: true });
    }

    // Handle payment success event
    const isSuccess =
      event.type === 'PAYMENT_SUCCESS_WEBHOOK' ||
      event.data?.payment?.payment_status === 'SUCCESS';

    if (isSuccess) {
      const orderId = event.data?.order?.order_id;
      if (orderId) {
        if (orderId.startsWith('WLT_') || orderId.startsWith('WALLET_')) {
          const orderAmount = Number(event.data?.order?.order_amount || event.data?.payment?.payment_amount || 0);
          const customerPhone =
            event.data?.customer_details?.customer_phone ||
            event.data?.order?.customer_details?.customer_phone;
          const customerName =
            event.data?.customer_details?.customer_name ||
            event.data?.order?.customer_details?.customer_name;
          const targetUser = event.data?.order?.order_tags?.user_id || customerPhone;
          if (targetUser && orderAmount > 0) {
            try {
              await creditUserWallet({
                userId: targetUser,
                amount: orderAmount,
                orderId,
                description: `Added cash to wallet via Cashfree Webhook (Order #${orderId})`,
                customerName,
                customerPhone,
              });
              console.log(`[Cashfree Webhook] Credited ₹${orderAmount} to wallet for user ${targetUser}`);
            } catch (wErr) {
              console.error('[Cashfree Webhook Wallet Error]:', wErr.message);
            }
          }
        } else {
          const { data: existingOrder } = await supabase
            .from('orders')
            .select('*')
            .eq('id', orderId)
            .maybeSingle();

          const webhookPaidAmt = Number(event.data?.order?.order_amount || event.data?.payment?.payment_amount || 0);
          const expectedTotal = Number(existingOrder?.total || 0);
          if (existingOrder && expectedTotal > 0 && webhookPaidAmt > 0 && webhookPaidAmt + 0.5 < expectedTotal) {
            console.warn(
              `[Cashfree Webhook] Amount mismatch on #${orderId}: paid ₹${webhookPaidAmt} < order total ₹${expectedTotal}. Skipping paid mark.`
            );
          } else {
            await transitionPendingOnlineOrderToPaidAndDeductStock(existingOrder, orderId);
            console.log(`[Cashfree Webhook] Order #${orderId} marked as paid in Supabase.`);

            if (existingOrder && isOrderCancelledStatus(existingOrder)) {
              try {
                await processCancellationRefundForOrder({
                  order: { ...existingOrder, payment_status: 'paid' },
                  reason: existingOrder.cancellation_reason || 'Payment succeeded after cancellation request',
                  actor: 'cashfree_webhook_reconcile',
                });
              } catch (recErr) {
                console.error('[Cashfree Webhook Cancelled Order Refund Error]:', recErr.message);
              }
            }
          }
        }
      }
    }

    // Handle payment failure / user drop webhook events cleanly without touching paid orders
    const eventTypeUpper = String(event.type || '').toUpperCase();
    const webhookPayStatus = String(event.data?.payment?.payment_status || '').toUpperCase();
    const isFailedOrDropped =
      eventTypeUpper === 'PAYMENT_FAILED_WEBHOOK' ||
      eventTypeUpper === 'PAYMENT_USER_DROPPED_WEBHOOK' ||
      eventTypeUpper === 'PAYMENT_CANCELLED_WEBHOOK' ||
      webhookPayStatus === 'FAILED' ||
      webhookPayStatus === 'USER_DROPPED' ||
      webhookPayStatus === 'CANCELLED';

    if (!isSuccess && isFailedOrDropped) {
      const orderId = event.data?.order?.order_id;
      if (orderId && !(orderId.startsWith('WLT_') || orderId.startsWith('WALLET_'))) {
        try {
          const { data: existingOrder } = await supabase
            .from('orders')
            .select('id, payment_status')
            .eq('id', orderId)
            .maybeSingle();
          const curPay = String(existingOrder?.payment_status || '').toLowerCase();
          if (existingOrder && curPay === 'pending') {
            await safeUpdateOrderRecord(orderId, { payment_status: 'failed' });
            console.log(`[Cashfree Webhook] Order #${orderId} payment_status marked failed (${webhookPayStatus || eventTypeUpper}).`);
          }
        } catch (fErr) {
          console.warn('[Cashfree Webhook Failed Sync Warning]:', fErr.message);
        }
      }
    }

    return res.json({ received: true });
  } catch (err) {
    console.error('[Cashfree Webhook Error]:', err.message);
    return res.status(500).json({ error: err.message });
  }
});

app.get('/', (_req, res) => {
  res.json({
    status: 'online',
    service: 'Sabzee Backend API',
    version: '1.0.0',
    timestamp: new Date().toISOString(),
  });
});

app.get('/api/health', (_req, res) => {
  res.json({
    ok: true,
    msg91WidgetConfigured: Boolean(MSG91_WIDGET_ID && MSG91_WIDGET_AUTH_KEY),
    widgetId: MSG91_WIDGET_ID ? `${MSG91_WIDGET_ID.slice(0, 6)}…` : null,
    endpoint: `${WIDGET_BASE}/sendOtpMobile`,
  });
});

/**
 * GET /api/cashfree/checkout
 * Official Cashfree JS v3 hosted checkout bridge for builds where Play Store native SDK
 * installer check blocks sideloaded APKs (supports UPI apps, Cards, NetBanking, Wallets).
 */
app.get('/api/cashfree/checkout', (req, res) => {
  const rawSession = String(req.query.session_id || '').trim();
  const rawOrderId = String(req.query.order_id || '').trim();
  const rawMode = String(req.query.mode || CASHFREE_ENV || 'PRODUCTION').trim().toUpperCase();

  if (!rawSession || !/^[A-Za-z0-9_-]{8,300}$/.test(rawSession) || !rawOrderId || !/^[A-Za-z0-9_-]{4,64}$/.test(rawOrderId)) {
    return res.status(400).send('Invalid payment session parameters.');
  }

  const cfMode = rawMode === 'SANDBOX' ? 'sandbox' : 'production';
  const safeSessionJson = JSON.stringify(rawSession);
  const safeOrderIdJson = JSON.stringify(rawOrderId);
  const safeModeJson = JSON.stringify(cfMode);
  const safeOrderText = rawOrderId.replace(/[<>&"']/g, '');

  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.setHeader('Cache-Control', 'no-store, no-cache, must-revalidate');
  return res.send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>SabzeeWala Secure Checkout</title>
  <script src="https://sdk.cashfree.com/js/v3/cashfree.js"></script>
  <style>
    body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: #f6faf6; color: #1b281c; display: flex; min-height: 100vh; align-items: center; justify-content: center; padding: 20px; box-sizing: border-box; }
    .card { width: 100%; max-width: 400px; background: #fff; border-radius: 18px; padding: 24px; box-shadow: 0 8px 24px rgba(0,0,0,.08); text-align: center; }
    .title { font-size: 18px; font-weight: 800; color: #1b5e20; margin: 0 0 8px; }
    .sub { font-size: 13px; color: #546e55; margin: 0 0 18px; line-height: 1.45; }
    .btn { display: block; width: 100%; border: 0; border-radius: 12px; padding: 14px 16px; font-size: 15px; font-weight: 700; cursor: pointer; text-decoration: none; box-sizing: border-box; }
    .btn-primary { background: #2e7d32; color: #fff; margin-bottom: 10px; }
    .btn-outline { background: #f1f8e9; color: #1b5e20; }
    .order-tag { font-size: 11px; color: #687c69; margin-bottom: 14px; font-weight: 600; }
  </style>
</head>
<body>
  <div class="card">
    <h1 class="title">Cashfree Secure Checkout</h1>
    <div class="order-tag">Order Ref: ${safeOrderText}</div>
    <p id="statusMsg" class="sub">Opening secure UPI / Card payment sheet...</p>
    <button id="payBtn" class="btn btn-primary" type="button">Continue Payment</button>
    <a id="returnBtn" class="btn btn-outline" href="sabzeewala://payment-return?order_id=${encodeURIComponent(rawOrderId)}">Return to SabzeeWala App</a>
  </div>
  <script>
    (function () {
      var sessionId = ${safeSessionJson};
      var orderId = ${safeOrderIdJson};
      var cfMode = ${safeModeJson};
      var appDeepLink = "sabzeewala://payment-return?order_id=" + encodeURIComponent(orderId);
      var statusEl = document.getElementById("statusMsg");
      var launched = false;

      function bounceToApp() {
        try { window.location.href = appDeepLink; } catch (_) {}
      }

      async function launchCheckout() {
        if (launched) return;
        launched = true;
        try {
          if (typeof Cashfree !== "function") {
            statusEl.textContent = "Unable to load Cashfree script. Tap Continue Payment or check internet.";
            launched = false;
            return;
          }
          var cashfree = Cashfree({ mode: cfMode });
          statusEl.textContent = "Complete your payment in the popup, then return to SabzeeWala.";
          var result = await cashfree.checkout({
            paymentSessionId: sessionId,
            redirectTarget: "_modal"
          });
          if (result && result.error) {
            statusEl.textContent = result.error.message || "Payment was not completed. Returning to app...";
          } else {
            statusEl.textContent = "Confirming transaction status with server...";
          }
          try {
            await fetch("/api/cashfree/order-status/" + encodeURIComponent(orderId));
          } catch (_) {}
          setTimeout(bounceToApp, 450);
        } catch (err) {
          launched = false;
          statusEl.textContent = (err && err.message) ? err.message : "Could not open Cashfree popup. Tap Continue Payment.";
        }
      }

      document.getElementById("payBtn").addEventListener("click", function () {
        launched = false;
        launchCheckout();
      });
      setTimeout(launchCheckout, 150);
    })();
  </script>
</body>
</html>`);
});

/**
 * GET /api/cashfree/return
 * Clean redirect landing page back into the mobile app via deep link.
 */
app.get('/api/cashfree/return', async (req, res) => {
  const rawOrderId = String(req.query.order_id || '').trim();
  const safeOrderText = rawOrderId.replace(/[<>&"']/g, '');
  const deepLink = rawOrderId
    ? `sabzeewala://payment-return?order_id=${encodeURIComponent(rawOrderId)}`
    : 'sabzeewala://payment-return';
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  return res.send(`<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8" /><meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Returning to SabzeeWala</title></head>
<body style="font-family:sans-serif;text-align:center;padding:40px 20px;background:#f6faf6;">
  <h2 style="color:#1b5e20;">Returning to SabzeeWala...</h2>
  <p style="color:#555;">Order ${safeOrderText || ''}</p>
  <a href="${deepLink}" style="display:inline-block;padding:12px 22px;background:#2e7d32;color:#fff;border-radius:10px;text-decoration:none;font-weight:700;">Open SabzeeWala App</a>
  <script>setTimeout(function(){ window.location.href = ${JSON.stringify(deepLink)}; }, 200);</script>
</body></html>`);
});

app.listen(PORT, () => {
  console.log(`Sabzee Auth Backend is running on port ${PORT}`);
  console.log(
    `MSG91 Widget: ${MSG91_WIDGET_ID ? 'configured' : 'MISSING'} → ${WIDGET_BASE}/sendOtpMobile`
  );
});
