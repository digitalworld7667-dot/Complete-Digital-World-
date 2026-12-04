import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS'
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply({ error: 'Method not allowed.' }, 405);

  const url = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const captchaSecret = Deno.env.get('HCAPTCHA_SECRET');
  if (!url || !serviceKey || !captchaSecret) {
    return reply({ error: 'Employee application service is not fully configured. Please contact MS Digital Tech.' }, 503);
  }

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return reply({ error: 'Invalid application data.' }, 400); }

  // Honeypot: bots that fill this hidden field are rejected.
  if (String(body.website || '').trim()) return reply({ success: true, message: 'Application received.' });

  const fullName = String(body.full_name || '').trim();
  const email = String(body.email || '').trim().toLowerCase();
  const phone = String(body.phone || '').trim();
  const address = String(body.address || '').trim();
  const education = String(body.education || '').trim();
  const emergency = String(body.emergency_contact || '').trim();
  const captchaToken = String(body.captcha_token || '').trim();

  if (fullName.length < 2 || fullName.length > 120) return reply({ error: 'Please enter your full name.' }, 400);
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 320) return reply({ error: 'Please enter a valid email address.' }, 400);
  if (!/^[0-9+()\-\s]{8,20}$/.test(phone)) return reply({ error: 'Please enter a valid phone number.' }, 400);
  if (!captchaToken) return reply({ error: 'Please complete CAPTCHA verification.' }, 400);
  if (String(body.declaration || '') !== 'on') return reply({ error: 'Please accept the application declaration.' }, 400);

  const captchaBody = new URLSearchParams({ secret: captchaSecret, response: captchaToken });
  const captchaResponse = await fetch('https://api.hcaptcha.com/siteverify', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: captchaBody
  });
  if (!captchaResponse.ok) return reply({ error: 'CAPTCHA verification service is unavailable. Please try again.' }, 503);
  const captchaResult = await captchaResponse.json();
  if (captchaResult.success !== true) return reply({ error: 'CAPTCHA verification failed. Please try again.' }, 400);

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: duplicate, error: duplicateError } = await admin
    .from('employee_applications')
    .select('id,status')
    .eq('email', email)
    .in('status', ['submitted', 'under_review', 'correction_required', 'approved'])
    .limit(1)
    .maybeSingle();
  if (duplicateError) return reply({ error: 'Could not validate the application. Please retry later.' }, 500);
  if (duplicate) return reply({ error: 'An application with this email is already submitted or approved.' }, 409);

  const { data, error } = await admin.from('employee_applications').insert({
    full_name: fullName,
    email,
    phone,
    address: address || null,
    education: education || null,
    emergency_contact: emergency || null,
    position: 'Field Executive',
    status: 'submitted'
  }).select('id,application_code').single();

  if (error?.code === '23505') return reply({ error: 'An application with this email is already submitted or approved.' }, 409);
  if (error || !data) return reply({ error: 'Application could not be saved. Please try again.' }, 500);
  return reply({ success: true, application_code: data.application_code, message: 'Application submitted successfully.' });
});
