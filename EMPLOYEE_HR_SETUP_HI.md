# MS Digital Tech — Employee Registration & HR Setup

This change adds a public Field Executive application portal, a Super Admin-only HR review page, and a separate employee portal.

## Routes

- `/employee-register.html` — public Field Executive application form.
- `/hr-dashboard.html` — Founder/Super Admin application review and employee list.
- `/employee-portal.html` — approved Field Executive sign-in and seven-day training overview.

The main Super Admin navigation gets an **Employee Management** entry. The public homepage gets a **Careers** link. Existing school, college, coaching, teacher, parent, student and Super Admin workspaces otherwise retain their existing navigation and routes.

## Database migration

Apply `supabase/migrations/202612050001_employee_registration_hr.sql` to the connected Supabase project before using the pages. It adds:

- `employee_applications`
- `employees`
- `employee_training`
- `employee_audit_logs`

It also allows the `field_executive` profile role and the `MSD-FE-########` login/employee code format.

All new tables have RLS enabled. Public users cannot query applications or employee records directly. Public submission and Founder approval are performed through Edge Functions.

## Edge Function deployment

Deploy these functions from their folders:

- `submit-employee-application` — public endpoint, validates hCaptcha server-side before saving an application.
- `review-employee-application` — validates the caller's active `super_admin` profile before approving, rejecting or requesting corrections.
- `secure-login` — extended to recognize `MSD-FE-...` Employee IDs, retaining the existing CAPTCHA and 24-hour login-lockout checks.

Both functions have `verify_jwt = false` in `supabase/config.toml` because the submit endpoint is public and the review endpoint performs its own user-JWT and Super Admin authorization checks in the function body. Do not remove those checks.

## Required Edge Function secret

Set `HCAPTCHA_SECRET` in Supabase Edge Function secrets. The public site key is already included in the registration page; the secret must never be placed in browser code or committed to GitHub.

If `HCAPTCHA_SECRET` is not configured, public applications intentionally fail closed with a configuration error.

## Approval workflow

1. Applicant submits the public form and completes hCaptcha.
2. The application appears in HR Dashboard with status `submitted`.
3. Founder can approve, reject or request correction.
4. Approval creates a Supabase Auth user, a `profiles` row with role `field_executive`, an employee record and seven training lessons.
5. HR receives the one-time temporary password in the approval response. Share it privately.
6. Employee signs in at `employee-portal.html` using the Employee ID and temporary password, completes CAPTCHA, and must change the password at first login. Login uses the existing `secure-login` lockout flow.

The temporary password is not stored in the employee table and is not displayed again after the approval response. If it is lost, use the existing authorized account recovery process.

## Important implementation boundary

This first delivery implements registration, review, account creation, employee profile, employee roster and the seven-day training overview. Attendance, daily field reports, school lead CRM, leave, salary and incentive workflows remain separate follow-up modules; do not represent those modules as active until they are implemented and tested.

## Manual release checks

- Apply the migration and verify all four tables have RLS enabled.
- Deploy both Edge Functions and set `HCAPTCHA_SECRET`.
- Test public application submission with valid and invalid CAPTCHA tokens.
- Test HR access with an active Super Admin and confirm a non-admin is denied.
- Approve a test application and confirm the profile role, employee code and seven training rows are created.
- Sign in through the employee portal using Employee ID, CAPTCHA and temporary password; confirm lockout protection and first-login password change work.
- Confirm employee accounts cannot access the main ERP workspace or another employee's data.
