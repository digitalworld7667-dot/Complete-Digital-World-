import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-push-webhook-secret",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...corsHeaders, "Content-Type": "application/json" },
});
const supabaseUrl = Deno.env.get("SUPABASE_URL")!;
const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const webhookSecret = Deno.env.get("PUSH_WEBHOOK_SECRET")!;
const vapidPublicKey = Deno.env.get("VAPID_PUBLIC_KEY")!;
const vapidPrivateKey = Deno.env.get("VAPID_PRIVATE_KEY")!;
const admin = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
webpush.setVapidDetails("mailto:support@msdigitaltech.in", vapidPublicKey, vapidPrivateKey);

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  if (!webhookSecret || req.headers.get("x-push-webhook-secret") !== webhookSecret) return json({ error: "Unauthorized webhook" }, 401);
  try {
    const payload = await req.json();
    if (payload?.type !== "INSERT" || payload?.table !== "user_notifications" || payload?.schema !== "public" || !payload?.record?.recipient_profile_id) {
      return json({ ignored: true, reason: "Unsupported webhook payload" });
    }
    const record = payload.record;
    const { data: subscriptions, error } = await admin.from("push_subscriptions")
      .select("id,endpoint,p256dh,auth").eq("user_id", record.recipient_profile_id);
    if (error) throw error;
    if (!subscriptions?.length) return json({ sent: 0, reason: "No registered devices" });
    const message = JSON.stringify({
      title: String(record.title || "MS Digital Tech").slice(0, 120),
      body: String(record.message || "You have a new update.").slice(0, 240),
      notificationId: record.id, eventType: record.event_type || "update", url: "/",
    });
    const results = await Promise.all(subscriptions.map(async (sub) => {
      try {
        await webpush.sendNotification({ endpoint: sub.endpoint, keys: { p256dh: sub.p256dh, auth: sub.auth } }, message, { TTL: 3600, urgency: "normal" });
        return { id: sub.id, sent: true };
      } catch (err) {
        const status = Number((err as { statusCode?: number })?.statusCode || 0);
        if (status === 404 || status === 410) await admin.from("push_subscriptions").delete().eq("id", sub.id);
        console.error("Push endpoint delivery failed", { status, subscriptionId: sub.id });
        return { id: sub.id, sent: false, status };
      }
    }));
    return json({ sent: results.filter((x) => x.sent).length, failed: results.filter((x) => !x.sent).length });
  } catch (error) {
    console.error("Push delivery failed", error);
    return json({ error: "Push delivery failed" }, 500);
  }
});
