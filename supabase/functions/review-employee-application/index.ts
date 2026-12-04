import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS'
};
const reply = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

const training = [
  ['Company Introduction', 'Learn the MS Digital Tech mission, institution types, services and customer promise.'],
  ['ERP Product Knowledge', 'Practice student, teacher, attendance, fees, homework, marks and notice workflows using a demo account.'],
  ['Communication Skills', 'Practice a polite introduction, appointment request, needs discovery and professional rejection handling.'],
  ['Product Demonstration', 'Deliver a clear 10–15 minute demonstration and explain only verified product features.'],
  ['Lead Management', 'Record institution name, authorized contact, consented contact details, needs and follow-up date.'],
  ['Supervised Field Practice', 'Accompany a trainer on institution visits and observe professional conduct.'],
  ['Final Assessment', 'Complete a role-play, product demo and lead-report exercise before independent field work.']
];

function randomHex(bytes: number) {
  const value = new Uint8Array(bytes);
  crypto.getRandomValues(value);
  return Array.from(value, (b) => b.toString(16).padStart(2, '0')).join('');
}
function temporaryPassword() {
  return randomHex(24) + 'Aa7!';
}
async function createLoginId(admin: any) {
  for (let attempt = 0; attempt < 12; attempt++) {
    const id = 'MSD-FE-' + String(10000000 + (crypto.getRandomValues(new Uint32Array(1))[0] % 90000000));
    const { data, error } = await admin.from('profiles').select('id').eq('login_id', id).maybeSingle();
    if (error) throw new Error('Could not allocate an employee login ID.');
    if (!data) return id;
  }
  throw new Error('Could not allocate a unique employee login ID. Please retry.');
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply({ error: 'Method not allowed.' }, 405);

  const url = Deno.env.get('SUPABASE_URL');
  const anon = Deno.env.get('SUPABASE_ANON_KEY');
  const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const jwt = (req.headers.get('Authorization') || '').replace(/^Bearer\\s+/i, '');
  if (!url || !anon || !service || !jwt) return reply({ error: 'A valid Founder session is required.' }, 401);

  const callerClient = createClient(url, anon, {
    global: { headers: { Authorization: 'Bearer ' + jwt } },
    auth: { persistSession: false }
  });
  const { data: { user: caller }, error: authError } = await callerClient.auth.getUser();
  if (authError || !caller) return reply({ error: 'Please sign in again.' }, 401);

  const admin = createClient(url, service, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: actor, error: actorError } = await admin
    .from('profiles').select('id,role,account_status').eq('id', caller.id).single();
  if (actorError || !actor || actor.role !== 'super_admin' || actor.account_status !== 'active') {
    return reply({ error: 'Only an active Super Admin can review employee applications.' }, 403);
  }

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return reply({ error: 'Invalid request.' }, 400); }
  const applicationId = String(body.application_id || '');
  const action = String(body.action || '');
  const note = String(body.note || '').trim().slice(0, 1000);
  if (!applicationId || !['approve', 'reject', 'request_correction'].includes(action)) {
    return reply({ error: 'Application and a valid review action are required.' }, 400);
  }

  const { data: application, error: applicationError } = await admin
    .from('employee_applications').select('*').eq('id', applicationId).single();
  if (applicationError || !application) return reply({ error: 'Application not found.' }, 404);
  if (!['submitted', 'under_review', 'correction_required'].includes(application.status)) {
    return reply({ error: 'This application has already been finalized.' }, 409);
  }

  if (action === 'reject' || action === 'request_correction') {
    if (!note) return reply({ error: 'Please enter a reason or correction note.' }, 400);
    const nextStatus = action === 'reject' ? 'rejected' : 'correction_required';
    const { error } = await admin.from('employee_applications').update({
      status: nextStatus,
      rejection_reason: action === 'reject' ? note : null,
      correction_note: action === 'request_correction' ? note : null,
      reviewed_by: caller.id,
      reviewed_at: new Date().toISOString(),
      updated_at: new Date().toISOString()
    }).eq('id', applicationId);
    if (error) return reply({ error: 'Could not update application status.' }, 500);
    await admin.from('employee_audit_logs').insert({
      actor_profile_id: caller.id,
      application_id: applicationId,
      action: nextStatus.toUpperCase(),
      details: { note }
    });
    return reply({ success: true, status: nextStatus });
  }

  const joiningDate = String(body.joining_date || new Date().toISOString().slice(0, 10));
  if (!/^\\d{4}-\\d{2}-\\d{2}$/.test(joiningDate)) return reply({ error: 'Invalid joining date.' }, 400);
  const salaryRaw = body.monthly_salary;
  const salary = salaryRaw === '' || salaryRaw === null || salaryRaw === undefined ? null : Number(salaryRaw);
  if (salary !== null && (!Number.isFinite(salary) || salary < 0 || salary > 10000000)) {
    return reply({ error: 'Please enter a valid monthly salary.' }, 400);
  }

  let loginId: string;
  try { loginId = await createLoginId(admin); }
  catch (error) { return reply({ error: error instanceof Error ? error.message : 'Login ID generation failed.' }, 503); }

  const password = temporaryPassword();
  const { data: authData, error: createAuthError } = await admin.auth.admin.createUser({
    email: application.email,
    password,
    email_confirm: true,
    user_metadata: { full_name: application.full_name }
  });
  if (createAuthError || !authData.user) {
    return reply({ error: createAuthError?.message || 'Could not create employee login. Check whether this email already has an account.' }, 400);
  }

  const profileId = authData.user.id;
  const { error: profileError } = await admin.from('profiles').insert({
    id: profileId,
    school_id: null,
    full_name: application.full_name,
    role: 'field_executive',
    login_id: loginId,
    must_change_password: true,
    account_status: 'active'
  });
  if (profileError) {
    await admin.auth.admin.deleteUser(profileId);
    return reply({ error: 'Employee profile could not be created: ' + profileError.message }, 500);
  }

  const { data: employee, error: employeeError } = await admin.from('employees').insert({
    profile_id: profileId,
    application_id: application.id,
    employee_code: loginId,
    full_name: application.full_name,
    email: application.email,
    phone: application.phone,
    address: application.address,
    education: application.education,
    emergency_contact: application.emergency_contact,
    job_title: 'Field Executive',
    joining_date: joiningDate,
    monthly_salary: salary,
    employment_status: 'active'
  }).select('id,employee_code').single();

  if (employeeError || !employee) {
    await admin.from('profiles').delete().eq('id', profileId);
    await admin.auth.admin.deleteUser(profileId);
    return reply({ error: 'Employee record could not be created: ' + (employeeError?.message || 'unknown error') }, 500);
  }

  const trainingRows = training.map((item, index) => ({
    employee_id: employee.id,
    day_number: index + 1,
    title: item[0],
    description: item[1]
  }));
  const { error: trainingError } = await admin.from('employee_training').insert(trainingRows);
  if (trainingError) {
    await admin.from('employees').delete().eq('id', employee.id);
    await admin.from('profiles').delete().eq('id', profileId);
    await admin.auth.admin.deleteUser(profileId);
    return reply({ error: 'Training checklist could not be initialized: ' + trainingError.message }, 500);
  }

  const { error: applicationUpdateError } = await admin.from('employee_applications').update({
    status: 'approved',
    reviewed_by: caller.id,
    reviewed_at: new Date().toISOString(),
    correction_note: null,
    rejection_reason: null,
    updated_at: new Date().toISOString()
  }).eq('id', applicationId);
  if (applicationUpdateError) {
    await admin.from('employees').delete().eq('id', employee.id);
    await admin.from('profiles').delete().eq('id', profileId);
    await admin.auth.admin.deleteUser(profileId);
    return reply({ error: 'Application approval could not be finalized: ' + applicationUpdateError.message }, 500);
  }

  await admin.from('employee_audit_logs').insert({
    actor_profile_id: caller.id,
    employee_id: employee.id,
    application_id: applicationId,
    action: 'EMPLOYEE_APPROVED',
    details: { employee_code: employee.employee_code, job_title: 'Field Executive' }
  });

  return reply({
    success: true,
    employee_code: employee.employee_code,
    login_id: loginId,
    email: application.email,
    temporary_password: password,
    employee_portal: '/employee-portal.html',
    message: 'Employee account created. Share the temporary password privately and require a password change at first login.'
  });
});
