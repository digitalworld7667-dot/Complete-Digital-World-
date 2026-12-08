import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...corsHeaders, 'Content-Type': 'application/json' },
});

async function hashIdentity(value: string): Promise<string> {
  const normalized = value.trim().toLowerCase();
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(normalized));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, '0')).join('');
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ error: 'Method not allowed' }, 405);

  const url = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !anonKey || !serviceKey) return json({ error: 'Server auth configuration missing.' }, 500);

  let body: { email?: string; login_id?: string; password?: string; captchaToken?: string };
  try { body = await req.json(); } catch { return json({ error: 'Invalid request.' }, 400); }
  const identifier = String(body.login_id || body.email || '').trim();
  const password = String(body.password || '');
  const captchaToken = String(body.captchaToken || '');
  if (!identifier || identifier.length > 320 || !password || password.length > 1024) {
    return json({ error: 'Enter your Login ID or email address and password.' }, 400);
  }
  if (!captchaToken) return json({ error: 'Please complete CAPTCHA verification.' }, 400);

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  let email = identifier.toLowerCase();
  let identityForLockout = email;

  if (!identifier.includes('@')) {
    if (!/^MSD-(STD|TCH|PAR|DRV|ADM|FE)-[0-9]{4,10}$/i.test(identifier)) {
      identityForLockout = identifier;
    } else {
      const { data: profile, error: lookupError } = await admin
        .from('profiles').select('id,account_status').eq('login_id', identifier.toUpperCase()).maybeSingle();
      if (lookupError) return json({ error: 'Login service temporarily unavailable. Please try again.' }, 503);
      if (!profile) {
        identityForLockout = identifier;
      } else {
        if (profile.account_status !== 'active') return json({ error: 'This account is not active. Please contact your school administrator.' }, 403);
        const { data: authData, error: authLookupError } = await admin.auth.admin.getUserById(profile.id);
        if (authLookupError || !authData.user?.email) return json({ error: 'The Login ID or password is incorrect.' }, 401);
        email = authData.user.email.toLowerCase();
        identityForLockout = email;
      }
    }
  }

  let identityHash: string;
  try {
    identityHash = await hashIdentity(identityForLockout);
    const { data: lockState, error: lockError } = await admin.rpc('check_login_lockout', { p_identity_hash: identityHash });
    if (lockError || !lockState) {
      console.error('Login lockout check failed:', lockError);
      return json({ error: 'Account security check is temporarily unavailable. Please try again.' }, 503);
    }
    if (lockState.locked) {
      return json({ error: 'Too many failed login attempts. This account is locked for 24 hours. Contact your Super Admin if you need help.' }, 429);
    }
  } catch (error) {
    console.error('Login lockout check failed:', error);
    return json({ error: 'Account security check is temporarily unavailable. Please try again.' }, 503);
  }

  const authClient = createClient(url, anonKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data, error } = await authClient.auth.signInWithPassword({
    email, password, options: { captchaToken }
  });

  if (error || !data.session || !data.user) {
    const authStatus = Number((error as { status?: number } | null)?.status || 0);
    const captchaFailure = /captcha/i.test(String(error?.message || ''));
    if (captchaFailure) return json({ error: 'CAPTCHA verification failed. Please complete the CAPTCHA again.' }, 400);
    if (authStatus === 400 || authStatus === 401) {
      const { data: failureState, error: failureError } = await admin.rpc('record_login_failure', {
        p_identity_hash: identityHash,
      });
      if (failureError) {
        console.error('Could not record failed login:', failureError);
        return json({ error: 'Login failed and account security could not be updated. Please try again later.' }, 503);
      }
      if (failureState?.locked) {
        return json({ error: 'Too many failed login attempts. This account is locked for 24 hours. Contact your Super Admin if you need help.' }, 429);
      }
    }
    return json({ error: 'The Login ID or password is incorrect.' }, 401);
  }

  const { error: clearError } = await admin.rpc('clear_login_failures', { p_identity_hash: identityHash });
  if (clearError) console.error('Could not clear successful login failure counter:', clearError);

  const { data: profileState, error: profileStateError } = await admin.from('profiles')
    .select('account_status').eq('id', data.user.id).maybeSingle();
  if (profileStateError) return json({ error: 'Account status could not be verified. Please contact your school administrator.' }, 503);
  if (!profileState || profileState.account_status !== 'active') {
    await admin.auth.admin.updateUserById(data.user.id, { ban_duration: '876000h' });
    return json({ error: 'This account is not active. Please contact your school administrator.' }, 403);
  }
  return json({ session: data.session, user: data.user });
});
