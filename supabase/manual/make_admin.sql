-- Dawaï — make an existing account a supervisor (run in the SQL Editor, after 035).
-- The account is created first in Authentication → Add user (email + password, "Auto confirm user").

insert into private.admins (user_id)
select id from auth.users where email = 'dawai.mrapp@gmail.com'
on conflict (user_id) do nothing;

-- Check: expected one row, supervisor = true, no pharmacy.
select u.email,
       exists (select 1 from private.admins a where a.user_id = u.id) as supervisor,
       exists (select 1 from public.pharmacy_members m where m.user_id = u.id) as has_pharmacy,
       (select count(*) from auth.mfa_factors f where f.user_id = u.id and f.status = 'verified') as linked_authenticators
from auth.users u
where u.email = 'dawai.mrapp@gmail.com';

-- EMERGENCY (lost phone: the second factor must be removed so the supervisor can sign in again with the password only):
--   delete from auth.mfa_factors
--   where user_id = (select id from auth.users where email = 'dawai.mrapp@gmail.com');
-- Then sign in at /admin and link a new authenticator app on the « الأمان » page.
