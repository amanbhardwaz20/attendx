// Public registration and sign-in route. It never returns internal Auth emails.
const baseUrl = Deno.env.get("SUPABASE_URL");
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const publicKey = Deno.env.get("SUPABASE_ANON_KEY");
const encoder = new TextEncoder();
const collegeId = /^[A-Z0-9][A-Z0-9/_-]{1,39}$/;
const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;
const invalidLogin = "Check your college ID and password. You can sign in once your application is approved.";
const unavailable = "Student access is temporarily unavailable. Please try again later.";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info, x-supabase-api-version",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
};

function answer(status: number, result: Record<string, unknown>) {
  return Response.json(result, { status, headers: cors });
}

async function service(path: string, body: Record<string, unknown>, method = "POST") {
  return await fetch(`${baseUrl}${path}`, {
    method,
    headers: { apikey: serviceKey!, Authorization: `Bearer ${serviceKey}`, "Content-Type": "application/json" },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(9500),
  });
}

async function rpc(path: string, body: Record<string, unknown>) {
  const result = await service(`/rest/v1/rpc/${path}`, body);
  if (!result.ok) throw new Error("Student access database request failed");
  if (result.status === 204) return null;
  return await result.json();
}

async function allow(action: string, input: string) {
  const digest = await crypto.subtle.digest("SHA-256", encoder.encode(input));
  const hash = Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
  return await rpc("allow_student_auth", { action_name: action, digest_key: hash }) === true;
}

async function signedRpc(req: Request, name: string, body: Record<string, unknown>) {
  const auth = req.headers.get("authorization");
  if (!auth?.startsWith("Bearer ")) return new Response(null, { status: 401 });
  return await fetch(`${baseUrl}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { apikey: publicKey!, Authorization: auth, "Content-Type": "application/json" },
    body: JSON.stringify(body), signal: AbortSignal.timeout(9500),
  });
}

async function passwordGrant(email: string, password: string) {
  return await fetch(`${baseUrl}/auth/v1/token?grant_type=password`, {
    method: "POST", headers: { apikey: publicKey!, "Content-Type": "application/json" },
    body: JSON.stringify({ email, password }), signal: AbortSignal.timeout(9500),
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return answer(405, { message: "Use POST." });
  if (!baseUrl || !serviceKey || !publicKey) return answer(503, { message: unavailable });

  try {
    if (Number(req.headers.get("content-length")) > 8192) return answer(413, { message: "Request too large." });
    // Stream a bounded payload even if Content-Length was omitted.
    const reader = req.body?.getReader();
    if (!reader) return answer(400, { message: "Enter your student details." });
    const decoder = new TextDecoder();
    let data = "";
    let size = 0;
    while (true) {
      const next = await reader.read();
      if (next.done) break;
      size += next.value.length;
      if (size > 8192) {
        await reader.cancel();
        return answer(413, { message: "Request too large." });
      }
      data += decoder.decode(next.value, { stream: true });
    }
    const input = JSON.parse(data + decoder.decode());
    if (input === null || typeof input !== "object" || Array.isArray(input)) {
      return answer(400, { message: "Enter your student details." });
    }
    const action = input.action;
    const id = typeof input.college_id === "string" ? input.college_id.trim().toUpperCase() : "";
    const email = typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
    const password = typeof input.password === "string" ? input.password : "";
    const validNewPassword = password.length >= 6 && encoder.encode(password).length <= 72;
    const ip = req.headers.get("cf-connecting-ip") ?? req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ?? "unknown";
    if (action === "forgot") {
      return answer(400, { message: "Use your registered email to receive a password reset link." });
    }
    if (action === "reset_student") {
      const target = input.student_id;
      if (typeof target !== "string" || !uuid.test(target)) return answer(400, { message: "Choose a student." });
      const permitted = await signedRpc(req, "admin_begin_student_password_reset", { student_key: target });
      if (!permitted.ok || await permitted.json() !== target) return answer(403, { message: "Admin access is required to reset a student password." });
      const suffix = Array.from(crypto.getRandomValues(new Uint8Array(8)), (byte) => byte.toString(16).padStart(2, "0")).join("");
      const temporary = `T9!${suffix}`;
      const expires = Math.floor(Date.now() / 1000) + 86400;
      const updated = await service(`/auth/v1/admin/users/${target}`, {
        password: temporary, app_metadata: { attendx_temporary_password: true, attendx_temporary_expires: expires },
      }, "PUT");
      if (!updated.ok) return answer(409, { message: "The temporary password could not be issued." });
      const completed = await signedRpc(req, "admin_complete_password_reset", { student_key: target });
      if (!completed.ok) console.warn("Password issued, but recovery request could not be closed", completed.status);
      return answer(200, { temporary_password: temporary, expires_at: new Date(expires * 1000).toISOString(), closed: completed.ok });
    }
    if (action === "change_password") {
      if (!validNewPassword) return answer(400, { message: "Use a password of at least 6 characters and at most 72 bytes." });
      const identityRequest = await signedRpc(req, "current_student_password_target", {});
      if (!identityRequest.ok) return answer(403, { message: "Sign in as the student to change the password." });
      const identity = await identityRequest.json();
      if (!identity || typeof identity.id !== "string" || !uuid.test(identity.id) || typeof identity.email !== "string") {
        return answer(403, { message: "Your password session expired. Ask an administrator for a new temporary password." });
      }
      if (!await allow("login_id", `change:${identity.id}`)) return answer(429, { message: "Too many attempts. Try again in a few minutes." });
      if (identity.temporary === true && /^T9![a-f0-9]{16}$/.test(password)) {
        return answer(400, { message: "Choose your own new password instead of the temporary password." });
      }
      if (identity.temporary !== true) {
        const current = input.current_password;
        if (typeof current !== "string" || current.length === 0 || current.length > 256 || current === password) {
          return answer(400, { message: "Enter your current password and choose a different new password." });
        }
        const verified = await passwordGrant(identity.email, current);
        if (!verified.ok) return answer(401, { message: "Your current password could not be verified." });
        const session = await verified.json();
        if (typeof session.access_token === "string") {
          // The password check created a throwaway session. End only that session.
          await fetch(`${baseUrl}/auth/v1/logout?scope=local`, {
            method: "POST", headers: { apikey: publicKey!, Authorization: `Bearer ${session.access_token}` },
            signal: AbortSignal.timeout(4000),
          }).catch(() => {});
        }
      }
      const updated = await service(`/auth/v1/admin/users/${identity.id}`, {
        password, app_metadata: { attendx_temporary_password: false, attendx_temporary_expires: null },
      }, "PUT");
      return updated.ok ? answer(200, { updated: true }) : answer(409, { message: "Password could not be changed. Check the project password requirements." });
    }
    const admin = action === "admin_login";
    if ((admin ? email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) : !collegeId.test(id)) ||
        password.length === 0 || password.length > 256 || !["register", "login", "admin_login"].includes(action)) {
      return answer(400, { message: admin ? "Enter a valid admin email and password." : "Enter a valid college ID and password." });
    }
    if (!await allow(action === "register" ? "register" : "login", ip)) return answer(429, { message: "Too many attempts. Try again in a few minutes." });

    if (action === "register") {
      const name = typeof input.full_name === "string" ? input.full_name.trim() : "";
      const branch = input.branch_id;
      const group = input.lab_group_id;
      const semRaw = input.semester_no;
      const semNo = semRaw === undefined || semRaw === null
        ? 1
        : typeof semRaw === "number" && Number.isInteger(semRaw)
        ? semRaw
        : Number.parseInt(String(semRaw), 10);
      if (!Number.isInteger(semNo) || semNo < 1 || semNo > 8) {
        return answer(400, { message: "Choose a semester between 1 and 8." });
      }
      if (name.length < 2 || name.length > 120 || email.length > 254 || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) ||
          typeof branch !== "string" || !uuid.test(branch) || typeof group !== "string" || !uuid.test(group) || !validNewPassword) {
        return answer(400, { message: "Check your name, email, branch, lab group and semester. Use a password of at least 6 characters and at most 72 bytes." });
      }
      const reservation = await service("/rest/v1/rpc/reserve_student_registration", {
        registration_email: email,
      });
      if (!reservation.ok) {
        console.warn("Student registration reservation failed", reservation.status);
        return answer(503, { message: "Student registration is temporarily unavailable. Please try again later." });
      }
      const result = await service("/auth/v1/admin/users", {
        email,
        password,
        email_confirm: true,
        app_metadata: { attendx_student: true },
        user_metadata: { full_name: name, enrollment: id, branch_id: branch, lab_group_id: group, semester_no: semNo },
      });
      if (!result.ok) {
        const rejection = await result.json().catch(() => null);
        if (rejection?.error_code === "weak_password" || rejection?.code === "weak_password") {
          return answer(400, { message: "Choose a stronger password that meets your college's password requirements." });
        }
        // An upstream database failure can also mean the enrollment ID is taken.
        console.warn("Student registration rejected by Auth", result.status);
        return answer(409, { message: "Could not submit the application. Check your details or ask the college administrator if this ID is already registered." });
      }
      return answer(200, { submitted: true });
    }

    if (!await allow("login_id", admin ? email : id)) return answer(429, { message: "Too many attempts. Try again in a few minutes." });
    const loginMessage = admin ? "Check your administrator email and password." : invalidLogin;
    const identity = admin
      ? await rpc("staff_auth_identity", { admin_email: email })
      : await rpc("student_auth_identity", { college_id: id });
    if (typeof identity !== "string") return answer(401, { message: loginMessage });
    const signedIn = await passwordGrant(identity, password);
    if (!signedIn.ok) return answer(signedIn.status === 429 ? 429 : 401, {
      message: signedIn.status === 429 ? "Too many attempts. Try again in a few minutes." : loginMessage,
    });
    const session = await signedIn.json();
    if (typeof session.refresh_token !== "string" || typeof session.access_token !== "string") {
      return answer(503, { message: unavailable });
    }
    return answer(200, { refresh_token: session.refresh_token, access_token: session.access_token });
  } catch (error) {
    if (error instanceof SyntaxError) return answer(400, { message: "Enter your student details." });
    console.error("Student access failed", error instanceof Error ? error.name : "unknown");
    return answer(503, { message: unavailable });
  }
});
