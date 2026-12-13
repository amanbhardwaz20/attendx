begin;
create schema attendx;
revoke all on schema attendx from public;
create type public.account_role as enum ('student','super_admin');
create type public.approval_state as enum ('pending','approved','rejected');
create type public.session_kind as enum ('lecture','lab','tutorial');
create type public.session_state as enum ('scheduled','conducted','cancelled');
create type public.attendance_state as enum ('present','absent','pending','cancelled','holiday');
create type public.lab_policy as enum ('by_session','equal_components','weighted_components');

create table public.branches (
 id uuid primary key default gen_random_uuid(), name text not null check(length(trim(name)) between 1 and 80),
 active boolean not null default true, created_at timestamptz not null default now()
);
create unique index branches_name on public.branches(lower(trim(name)));
create table public.lab_groups (like public.branches including defaults including constraints);
alter table public.lab_groups add primary key(id);
create unique index lab_groups_name on public.lab_groups(lower(trim(name)));
create table public.branch_lab_groups (
 branch_id uuid references public.branches, lab_group_id uuid references public.lab_groups,
 created_at timestamptz not null default now(), primary key(branch_id,lab_group_id)
);
create table public.app_settings (
 id boolean primary key default true check(id), threshold_bps int not null default 7500 check(threshold_bps between 1 and 10000),
 approval_required boolean not null default true, email_domain text check(email_domain ~ '^[a-z0-9][a-z0-9.-]*\.[a-z]{2,}$'),
 timezone text not null default 'Asia/Kolkata', mark_before int not null default 5 check(mark_before between 0 and 1440),
 mark_after int not null default 0 check(mark_after between 0 and 1440),
 updated_at timestamptz not null default now()
);
insert into public.app_settings default values;

create table public.profiles (
 id uuid primary key references auth.users on delete restrict, full_name text not null check(length(trim(full_name)) between 2 and 120),
 email text not null, enrollment text check(enrollment ~ '^[A-Z0-9][A-Z0-9/_-]{1,39}$'),
 branch_id uuid references public.branches, lab_group_id uuid references public.lab_groups,
 role public.account_role not null default 'student', status public.approval_state not null default 'pending',
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 check(role='super_admin' or (enrollment is not null and branch_id is not null and lab_group_id is not null))
);
create unique index profiles_enrollment on public.profiles(enrollment) where enrollment is not null;
create index profiles_roster on public.profiles(branch_id,lab_group_id) where role='student' and status='approved';
create table public.registration_requests (
 student_id uuid primary key references public.profiles, status public.approval_state not null default 'pending',
 decided_by uuid references public.profiles, decided_at timestamptz, reason text,
 created_at timestamptz not null default now()
);
create table public.subjects (
 id uuid primary key default gen_random_uuid(), name text not null check(length(trim(name)) between 1 and 120),
 code text not null check(length(trim(code)) between 1 and 30), active boolean not null default true,
 is_lab boolean not null default false, policy public.lab_policy not null default 'by_session',
 created_at timestamptz not null default now(), unique(code)
);
create table public.subject_branches (
 subject_id uuid references public.subjects, branch_id uuid references public.branches,
 primary key(subject_id,branch_id)
);
create table public.lab_components (
 id uuid primary key default gen_random_uuid(), subject_id uuid not null references public.subjects,
 name text not null check(length(trim(name)) between 1 and 120), weight numeric(12,4) not null default 1 check(weight > 0),
 active boolean not null default true, created_at timestamptz not null default now(),
 unique(subject_id,name), unique(id,subject_id)
);
create table public.class_sessions (
 id uuid primary key default gen_random_uuid(), subject_id uuid not null references public.subjects,
 component_id uuid, kind public.session_kind not null, local_date date not null,
 starts_at timestamptz not null, ends_at timestamptz not null, opens_at timestamptz not null, closes_at timestamptz not null,
 location text not null check(length(trim(location)) between 1 and 140),
 teacher text not null default '' check(length(teacher) <= 120), state public.session_state not null default 'scheduled',
 cancellation_reason text, created_at timestamptz not null default now(),
 foreign key(component_id,subject_id) references public.lab_components(id,subject_id),
 check((kind='lab') = (component_id is not null)),
 check(ends_at > starts_at and opens_at <= starts_at and closes_at >= starts_at)
);
create index session_dates on public.class_sessions(local_date, starts_at);
create table public.session_branches (
 session_id uuid references public.class_sessions, branch_id uuid references public.branches,
 primary key(session_id,branch_id)
);
create table public.session_lab_groups (
 session_id uuid references public.class_sessions, lab_group_id uuid references public.lab_groups,
 primary key(session_id,lab_group_id)
);
create table public.session_cancellation_branches (
 session_id uuid references public.class_sessions, branch_id uuid references public.branches,
 reason text not null, primary key(session_id,branch_id)
);
create table public.session_cancellation_groups (
 session_id uuid references public.class_sessions, lab_group_id uuid references public.lab_groups,
 reason text not null, primary key(session_id,lab_group_id)
);
create table public.college_events (
 id uuid primary key default gen_random_uuid(), title text not null check(length(trim(title)) between 1 and 120),
 event_date date not null, description text not null default '' check(length(description)<=1000),
 college_wide boolean not null default false, active boolean not null default true, created_at timestamptz not null default now()
);
create index college_event_dates on public.college_events(event_date) where active;
create table public.event_branches (event_id uuid references public.college_events,branch_id uuid references public.branches,primary key(event_id,branch_id));
create table public.event_lab_groups (event_id uuid references public.college_events,lab_group_id uuid references public.lab_groups,primary key(event_id,lab_group_id));
create table public.session_roster (
 session_id uuid references public.class_sessions, student_id uuid references public.profiles,
 branch_id uuid not null references public.branches, lab_group_id uuid not null references public.lab_groups,
 exclusion public.attendance_state check(exclusion in ('holiday','cancelled')),
 primary key(session_id,student_id)
);
create index session_roster_student on public.session_roster(student_id,session_id);
create table public.attendance (
 session_id uuid, student_id uuid, status public.attendance_state not null check(status in ('present','absent')),
 recorded_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 recorded_by uuid not null references public.profiles, correction_reason text,
 primary key(session_id,student_id), foreign key(session_id,student_id) references public.session_roster
);
create index attendance_student on public.attendance(student_id,session_id);

create table public.announcements (
 id uuid primary key default gen_random_uuid(), title text not null check(length(trim(title)) between 1 and 120),
 body text not null check(length(trim(body)) between 1 and 4000), author uuid not null references public.profiles,
 created_at timestamptz not null default now()
);
create table public.announcement_targets (
 id uuid primary key default gen_random_uuid(), announcement_id uuid not null references public.announcements,
 branch_id uuid references public.branches, lab_group_id uuid references public.lab_groups,
 check(num_nonnulls(branch_id,lab_group_id)<=1)
);
create unique index target_branch on public.announcement_targets(announcement_id,branch_id) where branch_id is not null;
create unique index target_group on public.announcement_targets(announcement_id,lab_group_id) where lab_group_id is not null;
create unique index target_all on public.announcement_targets(announcement_id) where branch_id is null and lab_group_id is null;
create table public.notifications (
 id uuid primary key default gen_random_uuid(), student_id uuid not null references public.profiles,
 category text not null, title text not null, body text not null, announcement_id uuid references public.announcements,
 created_at timestamptz not null default now(), read_at timestamptz
);
create index notifications_inbox on public.notifications(student_id,created_at desc);
create table public.push_devices (
 token text primary key check(length(token) between 30 and 4096), student_id uuid not null references public.profiles,
 updated_at timestamptz not null default now()
);
create index push_devices_student on public.push_devices(student_id);
create table public.push_outbox (
 notification_id uuid primary key references public.notifications, attempts int not null default 0,
 next_attempt timestamptz not null default now(), sent_at timestamptz, last_error text
);
create index push_outbox_ready on public.push_outbox(next_attempt) where sent_at is null;
create table public.admin_audit_logs (
 id bigint generated always as identity primary key, actor uuid references public.profiles, action text not null,
 entity text not null, record_key text, before_data jsonb, after_data jsonb, created_at timestamptz not null default now()
);
create index audit_recent on public.admin_audit_logs(created_at desc);

insert into public.branches(name) values ('CSE 1'),('CSE 2'),('IT'),('ECE'),('ACP'),('Cyber Security'),('AI');
insert into public.lab_groups(name) select 'LG'||n from generate_series(1,8)n;

create function attendx.audit() returns trigger language plpgsql security definer set search_path = '' as $$
declare old_row jsonb; new_row jsonb; row_data jsonb;
begin
 if tg_op <> 'INSERT' then old_row := to_jsonb(old); end if;
 if tg_op <> 'DELETE' then new_row := to_jsonb(new); end if;
 row_data := coalesce(new_row,old_row);
 if exists(select 1 from public.profiles where id=auth.uid() and role='super_admin') then
  insert into public.admin_audit_logs(actor,action,entity,record_key,before_data,after_data)
  values(auth.uid(),tg_op,tg_table_name,coalesce(row_data->>'id',row_data->>'session_id',row_data->>'student_id'),old_row,new_row);
 end if;
 return coalesce(new,old);
end $$;
do $$
declare table_name text;
begin
 foreach table_name in array array['profiles','branches','lab_groups','branch_lab_groups','subjects','subject_branches','lab_components','class_sessions',
 'session_branches','session_lab_groups','session_cancellation_branches','session_cancellation_groups','session_roster','attendance','college_events','event_branches','event_lab_groups','announcements','announcement_targets','app_settings','registration_requests']
 loop
  execute format('create trigger audit_row after insert or update or delete on public.%I for each row execute function attendx.audit()',table_name);
 end loop;
end $$;
commit;
