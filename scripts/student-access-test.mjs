import assert from 'node:assert/strict';
import test from 'node:test';

let handler;
const secret = 'server-test-fixture';
const enrollment = 'TEST/123';
const applicant = '11111111-1111-4111-8111-111111111111';
const approvedEmail = 'student-11111111111111111111111111111111@id.attendx.invalid';
const password = 'test-only-password';
const staffEmail = 'owner@example.test';

globalThis.Deno = {
  env: { get: (key) => ({
    SUPABASE_URL: 'https://backend.example.test',
    SUPABASE_SERVICE_ROLE_KEY: secret,
    SUPABASE_ANON_KEY: 'public-test-fixture',
  })[key] },
  serve(callback) { handler = callback; },
};

await import('../supabase/functions/student-access/index.ts');

let eligible = false;
let lastIssued = '';
let temporary = false;
let upstream = [];
let reservedEmail;
let registrationError;
globalThis.fetch = async (input, options) => {
  const path = new URL(input).pathname;
  const body = options.body ? JSON.parse(options.body) : {};
  upstream.push(path);
  switch (path) {
    case '/rest/v1/rpc/allow_student_auth':
      assert.equal(options.headers.apikey, secret);
      assert.match(body.digest_key, /^[0-9a-f]{64}$/);
      return Response.json(true);
    case '/rest/v1/rpc/reserve_student_registration':
      assert.equal(options.headers.apikey, secret);
      assert.match(body.registration_email, /^student-[a-f0-9]{32}@id\.attendx\.invalid$/);
      reservedEmail = body.registration_email;
      return new Response(null, { status: 204 });
    case '/auth/v1/admin/users':
      assert.equal(options.headers.apikey, secret);
      assert.match(body.email, /^student-[a-f0-9]{32}@id\.attendx\.invalid$/);
      assert.equal(body.email, reservedEmail);
      assert.equal(body.email_confirm, true);
      assert.deepEqual(body.app_metadata, { attendx_student: true });
      assert.equal(body.user_metadata.enrollment, enrollment);
      assert.equal(body.password, password);
      if (registrationError) return registrationError;
      return Response.json({ id: applicant });
    case '/rest/v1/rpc/student_auth_identity':
      assert.equal(body.college_id, enrollment);
      return Response.json(eligible ? approvedEmail : null);
    case '/rest/v1/rpc/staff_auth_identity':
      assert.equal(body.admin_email, staffEmail);
      return Response.json(staffEmail);
    case '/auth/v1/token':
      assert.ok([approvedEmail, staffEmail].includes(body.email));
      assert.equal(body.password, password);
      return Response.json({ access_token: 'test-access', refresh_token: 'test-refresh' });
    case '/rest/v1/rpc/admin_begin_student_password_reset':
      return options.headers.Authorization === 'Bearer admin-fixture'
        ? Response.json(applicant)
        : new Response(null, { status: 403 });
    case '/rest/v1/rpc/admin_complete_password_reset':
      assert.equal(options.headers.Authorization,'Bearer admin-fixture');
      assert.equal(body.student_key,applicant);
      return new Response(null,{status:204});
    case '/rest/v1/rpc/request_student_password_reset':
      assert.equal(body.college_id,enrollment);
      assert.equal(options.headers.apikey,secret);
      return Response.json(null);
    case '/rest/v1/rpc/current_student_password_target':
      return options.headers.Authorization==='Bearer student-fixture'
        ? Response.json({id:applicant,email:approvedEmail,temporary})
        : new Response(null,{status:403});
    case '/auth/v1/logout':
      return new Response(null,{status:204});
    case `/auth/v1/admin/users/${applicant}`:
      assert.equal(options.method, 'PUT');
      assert.equal(options.headers.apikey, secret);
      if (body.app_metadata.attendx_temporary_password) {
        assert.match(body.password,/^T9![a-f0-9]{16}$/);
        assert.ok(body.app_metadata.attendx_temporary_expires>Math.floor(Date.now()/1000));
        lastIssued=body.password;
      } else {
        assert.equal(body.password,'updated-test-password');
        assert.equal(body.app_metadata.attendx_temporary_expires,null);
      }
      return Response.json({ id: applicant });
    default:
      throw new Error('Unexpected simulated upstream request');
  }
};

function request(body, jwt) {
  return handler(new Request('http://localhost/', {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      ...(jwt ? { authorization: `Bearer ${jwt}` } : {}),
    },
    body: JSON.stringify(body),
  }));
}

const registration = {
  action: 'register', college_id: enrollment.toLowerCase(), password,
  full_name: 'Example Student', branch_id: applicant, lab_group_id: applicant,
};

test('application reserves its identity before Auth creates the account and returns no session', async () => {
  upstream = [];
  const result = await request(registration);
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), { submitted: true });
  assert.deepEqual(upstream, [
    '/rest/v1/rpc/allow_student_auth',
    '/rest/v1/rpc/reserve_student_registration',
    '/auth/v1/admin/users',
  ]);
});

test('password policy errors give a safe, specific registration message', async () => {
  registrationError = Response.json({ code: 'weak_password', msg: 'Internal details' }, { status: 422 });
  try {
    const result = await request(registration);
    assert.equal(result.status, 400);
    assert.match((await result.json()).message, /^Choose a stronger password/);
  } finally {
    registrationError = undefined;
  }
});

test('pending student gets neither password exchange nor session; approved student can sign in', async () => {
  upstream = [];
  let result = await request({ action: 'login', college_id: enrollment, password });
  assert.equal(result.status, 401);
  assert.ok(!upstream.includes('/auth/v1/token'));
  eligible = true;
  result = await request({ action: 'login', college_id: enrollment, password });
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), { access_token: 'test-access', refresh_token: 'test-refresh' });
});

test('administrator email mode resolves independently of student sign-in', async () => {
  const result = await request({ action: 'admin_login', email: staffEmail, password });
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), { access_token: 'test-access', refresh_token: 'test-refresh' });
});

test('admin password reset requires permission before using the server key', async () => {
  upstream = [];
  const requestBody = { action: 'reset_student', student_id: applicant, password };
  let result = await request(requestBody, 'student-fixture');
  assert.equal(result.status, 403);
  assert.deepEqual(upstream, ['/rest/v1/rpc/admin_begin_student_password_reset']);
  result = await request(requestBody, 'admin-fixture');
  assert.equal(result.status, 200);
  const resultBody=await result.json();
  assert.equal(resultBody.temporary_password,lastIssued);
  assert.equal(resultBody.closed,true);
});


test('student recovery request returns a generic acknowledgement without changing a password',async()=>{
  upstream=[];
  const result=await request({action:'forgot',college_id:enrollment});
  assert.equal(result.status,200);
  assert.deepEqual(await result.json(),{submitted:true});
  assert.deepEqual(upstream,['/rest/v1/rpc/allow_student_auth','/rest/v1/rpc/request_student_password_reset']);
});

test('temporary sign-in can change its own password without knowing a previous password',async()=>{
  upstream=[];
  temporary=true;
  const result=await request({action:'change_password',password:'updated-test-password'},'student-fixture');
  assert.equal(result.status,200);
  assert.deepEqual(await result.json(),{updated:true});
  assert.ok(!upstream.includes('/auth/v1/token'));
  const reuse=await request({action:'change_password',password:lastIssued},'student-fixture');
  assert.equal(reuse.status,400);
});

test('ordinary password change verifies the current password',async()=>{
  upstream=[];
  temporary=false;
  const result=await request({action:'change_password',password:'updated-test-password',current_password:password},'student-fixture');
  assert.equal(result.status,200);
  assert.ok(upstream.includes('/auth/v1/token') && upstream.includes('/auth/v1/logout'));
  const rejected=await request({action:'change_password',password:'1234'},'student-fixture');
  assert.equal(rejected.status,400);
});
