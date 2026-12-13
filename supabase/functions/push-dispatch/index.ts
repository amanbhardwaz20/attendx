type ServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
};

type Delivery = {
  notification_id: string;
  tokens: string[];
  attempts: number;
};

const encoder = new TextEncoder();

function environment(name: string) {
  const value = Deno.env.get(name);
  if (!value) throw new Error(`Missing server configuration: ${name}`);
  return value;
}

async function authorized(provided: string, expected: string) {
  const hashes = await Promise.all([provided, expected].map(async (value) =>
    new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(value)))
  ));
  return hashes[0].reduce((difference, byte, index) =>
    difference | (byte ^ hashes[1][index]), 0) === 0;
}

function base64Url(bytes: Uint8Array) {
  return btoa(String.fromCharCode(...bytes))
    .replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}

let oauthCache: { token: string; expires: number } | undefined;

async function accessToken(account: ServiceAccount) {
  const now = Math.floor(Date.now() / 1000);
  if (oauthCache && oauthCache.expires > now + 60) return oauthCache.token;
  const tokenUrl = "https://oauth2.googleapis.com/token";
  const jsonPart = (value: Record<string, string | number>) => base64Url(encoder.encode(JSON.stringify(value)));
  const unsigned = [
    jsonPart({ alg: "RS256", typ: "JWT" }),
    jsonPart({ iss: account.client_email, scope: "https://www.googleapis.com/auth/firebase.messaging", aud: tokenUrl, iat: now, exp: now + 3600 }),
  ].join(".");
  const rawKey = account.private_key.replace(/-----[^-]+-----|\s/g, "");
  const key = await crypto.subtle.importKey("pkcs8", Uint8Array.from(atob(rawKey), (char) => char.charCodeAt(0)),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, encoder.encode(unsigned));
  const response = await fetch(tokenUrl, {
    method: "POST",
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${base64Url(new Uint8Array(signature))}`,
    }),
    signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Error(`FCM authorization failed (${response.status})`);
  const result = await response.json();
  if (typeof result.access_token !== "string") throw new Error("FCM authorization returned no access token");
  oauthCache = { token: result.access_token, expires: now + Number(result.expires_in ?? 3600) };
  return result.access_token as string;
}

async function send(project: string, access: string, token: string, notification: string) {
  try {
    const response = await fetch(
      `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(project)}/messages:send`,
      {
        method: "POST",
        headers: { Authorization: `Bearer ${access}`, "Content-Type": "application/json" },
        body: JSON.stringify({ message: {
          token,
          notification: { title: "AttendX", body: "You have a new update in your inbox." },
          data: { notification_id: notification },
          android: { notification: { tag: notification } },
          apns: { headers: { "apns-collapse-id": notification } },
        } }),
        signal: AbortSignal.timeout(8500),
      },
    );
    if (response.ok) return { invalid: false, error: null };
    const result = await response.json().catch(() => ({}));
    const unregistered = Array.isArray(result.error?.details) &&
      result.error.details.some((detail: { errorCode?: string }) => detail.errorCode === "UNREGISTERED");
    return { invalid: unregistered, error: unregistered ? null : `FCM HTTP ${response.status}` };
  } catch {
    return { invalid: false, error: "FCM network error" };
  }
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return new Response(null, { status: 405 });
  try {
    if (!await authorized(request.headers.get("x-attendx-dispatch-key") ?? "", environment("PUSH_DISPATCH_SECRET"))) {
      return new Response(null, { status: 401 });
    }
    const base = environment("SUPABASE_URL");
    const key = environment("SUPABASE_SERVICE_ROLE_KEY");
    async function rpc<T>(method: string, args: Record<string, unknown>): Promise<T> {
      const result = await fetch(`${base}/rest/v1/rpc/${method}`, {
        method: "POST",
        headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
        body: JSON.stringify(args), signal: AbortSignal.timeout(10000),
      });
      if (!result.ok) throw new Error(`Dispatch database returned ${result.status}`);
      if (result.status === 204) return undefined as T;
      return await result.json();
    }
    const account: ServiceAccount = JSON.parse(environment("FCM_SERVICE_ACCOUNT_JSON"));
    const access = await accessToken(account);
    const deliveries = await rpc<Delivery[]>("claim_push", { batch_size: 24 });
    let failed = 0;
    for (let offset = 0; offset < deliveries.length; offset += 8) {
      await Promise.all(deliveries.slice(offset, offset + 8).map(async (delivery) => {
        const receipts = await Promise.all(delivery.tokens.map(async (token) => ({
          token, ...await send(account.project_id, access, token, delivery.notification_id),
        })));
        const error = receipts.find((receipt) => receipt.error)?.error ?? null;
        if (error) failed++;
        await rpc("finish_push", {
          notification_key: delivery.notification_id,
          attempt_number: delivery.attempts,
          error_text: error,
          invalid_tokens: receipts.filter((receipt) => receipt.invalid).map((receipt) => receipt.token),
        });
      }));
    }
    return Response.json({ processed: deliveries.length, retrying: failed });
  } catch {
    return Response.json({ error: "Unable to dispatch push notifications" }, { status: 503 });
  }
});
