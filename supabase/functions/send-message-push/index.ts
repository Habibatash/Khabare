import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

type ServiceAccount = {
  project_id: string;
  client_email: string;
  private_key: string;
};

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function base64Url(value: Uint8Array | string): string {
  const bytes = typeof value === "string" ? new TextEncoder().encode(value) : value;
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/g, "");
}

function pemToBytes(pem: string): Uint8Array {
  const normalized = pem.replace(/\\n/g, "\n");
  const body = normalized
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\s/g, "");
  const binary = atob(body);
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

async function getGoogleAccessToken(account: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const jwtHeader = base64Url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const jwtClaims = base64Url(JSON.stringify({
    iss: account.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3500,
  }));
  const unsigned = jwtHeader + "." + jwtClaims;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemToBytes(account.private_key),
    { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(await crypto.subtle.sign(
    "RSASSA-PKCS1-v1_5",
    key,
    new TextEncoder().encode(unsigned),
  ));
  const assertion = unsigned + "." + base64Url(signature);

  const response = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion,
    }),
  });
  const payload = await response.json();
  if (!response.ok || typeof payload.access_token !== "string") {
    throw new Error("Google OAuth token exchange failed.");
  }
  return payload.access_token as string;
}

Deno.serve(async (request: Request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return Response.json({ error: "Method not allowed" }, {
      status: 405,
      headers: corsHeaders,
    });
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceRole = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    const serviceAccountJson = Deno.env.get("GOOGLE_SERVICE_ACCOUNT_JSON");
    if (!supabaseUrl || !anonKey || !serviceRole || !serviceAccountJson) {
      return Response.json({ error: "Push service is not configured." }, {
        status: 503,
        headers: corsHeaders,
      });
    }

    const authorization = request.headers.get("Authorization");
    if (!authorization) {
      return Response.json({ error: "Authentication required." }, {
        status: 401,
        headers: corsHeaders,
      });
    }

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authorization } },
      auth: { persistSession: false, autoRefreshToken: false },
    });
    const { data: authResult, error: authError } = await userClient.auth.getUser();
    if (authError || !authResult.user) {
      return Response.json({ error: "Invalid session." }, {
        status: 401,
        headers: corsHeaders,
      });
    }
    const senderId = authResult.user.id;

    const body = await request.json().catch(() => ({}));
    const messageId = typeof body.message_id === "string" ? body.message_id : "";
    if (!messageId || messageId.length > 64) {
      return Response.json({ error: "A valid message_id is required." }, {
        status: 400,
        headers: corsHeaders,
      });
    }

    const admin = createClient(supabaseUrl, serviceRole, {
      auth: { persistSession: false, autoRefreshToken: false },
    });

    const { data: message, error: messageError } = await admin
      .from("messages")
      .select("id,chat_id,sender_id,is_deleted")
      .eq("id", messageId)
      .maybeSingle();
    if (messageError || !message || message.sender_id !== senderId || message.is_deleted) {
      return Response.json({ error: "Message not found or not owned by caller." }, {
        status: 404,
        headers: corsHeaders,
      });
    }

    const { data: senderMembership } = await admin
      .from("chat_members")
      .select("chat_id")
      .eq("chat_id", message.chat_id)
      .eq("user_id", senderId)
      .maybeSingle();
    if (!senderMembership) {
      return Response.json({ error: "Chat membership is required." }, {
        status: 403,
        headers: corsHeaders,
      });
    }

    const [{ data: chat }, { data: senderProfile }, { data: memberships }] = await Promise.all([
      admin.from("chats").select("name,is_group").eq("id", message.chat_id).maybeSingle(),
      admin.from("profiles").select("name").eq("id", senderId).maybeSingle(),
      admin.from("chat_members").select("user_id,is_muted").eq("chat_id", message.chat_id).neq("user_id", senderId),
    ]);

    const recipientIds = (memberships ?? [])
      .filter((member) => member.is_muted !== true)
      .map((member) => member.user_id as string);
    if (recipientIds.length === 0) {
      return Response.json({ sent: 0, reason: "No unmuted recipients." }, {
        headers: corsHeaders,
      });
    }

    let allowedRecipientIds = recipientIds;
    if (chat?.is_group !== true) {
      const [{ data: blockedBySender }, { data: blockedSender }] = await Promise.all([
        admin.from("user_blocks").select("blocked_id")
          .eq("blocker_id", senderId).in("blocked_id", recipientIds),
        admin.from("user_blocks").select("blocker_id")
          .in("blocker_id", recipientIds).eq("blocked_id", senderId),
      ]);
      const blocked = new Set<string>();
      for (const row of blockedBySender ?? []) blocked.add(row.blocked_id as string);
      for (const row of blockedSender ?? []) blocked.add(row.blocker_id as string);
      allowedRecipientIds = recipientIds.filter((id) => !blocked.has(id));
    }

    if (allowedRecipientIds.length === 0) {
      return Response.json({ sent: 0, reason: "No eligible recipients." }, {
        headers: corsHeaders,
      });
    }

    const { data: tokenRows, error: tokenError } = await admin
      .from("device_push_tokens")
      .select("token,user_id")
      .in("user_id", allowedRecipientIds);
    if (tokenError) throw tokenError;
    if (!tokenRows || tokenRows.length === 0) {
      return Response.json({ sent: 0, reason: "No registered device tokens." }, {
        headers: corsHeaders,
      });
    }

    const serviceAccount = JSON.parse(serviceAccountJson) as ServiceAccount;
    if (!serviceAccount.project_id || !serviceAccount.client_email || !serviceAccount.private_key) {
      return Response.json({ error: "Firebase service account secret is invalid." }, {
        status: 503,
        headers: corsHeaders,
      });
    }
    const accessToken = await getGoogleAccessToken(serviceAccount);
    const title = chat?.is_group === true && chat.name
      ? String(chat.name)
      : String(senderProfile?.name || "خبرې");
    const fcmUrl = "https://fcm.googleapis.com/v1/projects/" +
      serviceAccount.project_id + "/messages:send";

    let sent = 0;
    const invalidTokens: string[] = [];
    for (const row of tokenRows) {
      const response = await fetch(fcmUrl, {
        method: "POST",
        headers: {
          authorization: "Bearer " + accessToken,
          "content-type": "application/json",
        },
        body: JSON.stringify({
          message: {
            token: row.token,
            notification: {
              title,
              body: "New message • Open Khabare to view it.",
            },
            data: {
              type: "new_message",
              chat_id: String(message.chat_id),
              message_id: String(message.id),
            },
            android: {
              priority: "high",
              notification: {
                channel_id: "messages",
                sound: "default",
              },
            },
          },
        }),
      });

      if (response.ok) {
        sent += 1;
      } else {
        const failure = await response.json().catch(() => ({}));
        const details = failure?.error?.details;
        const unregistered = Array.isArray(details) && details.some(
          (detail: { errorCode?: string }) => detail.errorCode === "UNREGISTERED",
        );
        if (response.status === 404 || unregistered) invalidTokens.push(row.token as string);
      }
    }

    if (invalidTokens.length > 0) {
      await admin.from("device_push_tokens").delete().in("token", invalidTokens);
    }

    return Response.json({
      sent,
      removedInvalidTokens: invalidTokens.length,
    }, { headers: corsHeaders });
  } catch (error) {
    console.error("send-message-push failed:", error instanceof Error ? error.message : "unknown error");
    return Response.json({ error: "Push delivery failed." }, {
      status: 500,
      headers: corsHeaders,
    });
  }
});
