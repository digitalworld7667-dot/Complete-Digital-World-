# MS Digital Tech — Next-Generation Product Roadmap

## Product direction
Build MS Digital Tech as one multi-institution education platform for schools, colleges and coaching centres, with distinct workspaces for Super Admin, each institution type, students, parents, teachers and bus drivers.

## Guardrails
- Preserve the existing production application and Supabase data model unless a reviewed migration is required.
- Keep Super Admin and institution-admin navigation separate.
- Keep the existing desktop admin experience stable while mobile experiences are improved independently.
- Do not claim a feature is complete until it is tested with the appropriate role and institution scope.
- Enforce permissions and institution isolation in Supabase RLS and trusted server-side functions, not only in the browser.
- Never place service-role keys, provider secrets or private credentials in browser files or Git history.
- Create and test changes on a feature branch before merging or deploying.

## Existing foundation found in source review
- Static HTML/CSS/JavaScript PWA with a web app manifest and service worker.
- Supabase Auth client uses a browser publishable key.
- Existing role workspaces include Super Admin, School Admin, Teacher, Parent, Student and Bus Driver.
- The source already includes institution-aware School/College/Coaching labels and conditional admin navigation.
- Existing modules include institution requests, subscriptions, students, staff, attendance, marks, flexible fee structures, fee payments, homework, notices, timetable, events, buses, bus logs, notifications and support.
- Mobile-specific role dashboard markup/styles already exist for students, parents, teachers and bus drivers.

## Delivery phases

### Phase 1 — Stabilise and audit
1. Verify PWA install/update behaviour on Android Chrome and iOS Safari.
2. Review authentication, registration, password reset and role routing.
3. Run static JavaScript checks and review browser-console errors.
4. Map each UI module to its database tables, RLS policies and Edge Functions.
5. Test one disposable account per role and cross-institution isolation in a staging environment.

### Phase 2 — Distinct mobile experiences
1. Review student, parent, teacher and driver dashboards separately.
2. Preserve separate admin navigation for Super Admin and each institution admin.
3. Improve mobile information hierarchy, accessibility, loading states and empty/error states.
4. Keep desktop admin styling unchanged unless separately approved.

### Phase 3 — Institution workflows
1. Validate flexible fee structures for class-wise, student-wise, session-wise and recurring/one-time charges.
2. Validate payment collection, partial payments, discounts, waivers, late fees and receipts.
3. Validate attendance, homework, marks, timetable, transport and staff salary workflows.
4. Confirm subscription plan restrictions are enforced server-side.

### Phase 4 — Connected platform
1. Add reliable push notification subscription and delivery monitoring.
2. Add offline-safe read-only access to carefully selected non-sensitive information.
3. Add institution-level reporting and operational analytics.
4. Introduce AI assistance as an advisory layer with explicit user confirmation for consequential actions.

### Phase 5 — Release readiness
1. Run accessibility, performance, mobile browser and PWA update checks.
2. Review privacy, data retention, consent and security controls.
3. Test backups, migrations and rollback procedures.
4. Prepare Android Play Store packaging only after the PWA experience is stable.

## Current first change
The PWA manifest now presents the installed product as the broader MS Digital Tech Education Platform rather than only a School ERP. The service-worker cache namespace is incremented so clients can pick up the revised app shell on the next deployment.

## Not yet verified
No live Supabase migration, Edge Function deployment, production database write, Play Store publication or live end-to-end role test is performed by this roadmap commit.
