// @ts-nocheck

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (data: unknown, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

export async function handleClubReportBatch(req: Request) {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization") ?? "";
  const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
  const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
  if (!authHeader || !supabaseUrl || !supabaseAnonKey) {
    return json({ error: "Missing authenticated Supabase function context." }, 401);
  }

  try {
    const body = await req.json();
    const showId = String(body.show_id ?? "").trim();
    const deliveries = Array.isArray(body.deliveries) ? body.deliveries : [];
    if (!showId || deliveries.length === 0) {
      return json({ error: "show_id and deliveries are required." }, 400);
    }

    const forceResend = body.force_resend === true;
    const resendMessage = String(body.resend_message ?? "").trim();
    if (forceResend && !resendMessage) {
      return json({error: "Add a message explaining why these reports are being resent."}, 400);
    }
    const results = [];
    const batchSize = 4;
    for (let start = 0; start < deliveries.length; start += batchSize) {
      const batch = deliveries.slice(start, start + batchSize);
      const outcomes = await Promise.all(batch.map(async (delivery) => {
        const response = await fetch(`${supabaseUrl}/functions/v1/send-report-email`, {
          method: "POST",
          headers: {
            "Authorization": authHeader,
            "apikey": supabaseAnonKey,
            "Content-Type": "application/json",
          },
          body: JSON.stringify({
            show_id: showId,
            artifact_ids: delivery.artifact_ids,
            to: delivery.to,
            subject: delivery.subject,
            message: forceResend ? resendMessage : delivery.message,
            force_resend: forceResend,
            resend_scope: "bulk",
          }),
        });
        const data = await response.json().catch(() => ({}));
        return {
          to: delivery.to,
          ok: response.ok && data?.ok === true,
          skipped: data?.skipped === true,
          already_sent: data?.already_sent === true,
          error: data?.error ?? data?.message ?? null,
        };
      }));
      results.push(...outcomes);
    }

    const sentCount = results.filter((result) => result.ok && !result.already_sent && !result.skipped).length;
    const alreadySentCount = results.filter((result) => result.ok && result.already_sent).length;
    const skippedCount = results.filter((result) => result.ok && result.skipped).length;
    const failures = results.filter((result) => !result.ok);
    return json({
      ok: true,
      sent_count: sentCount,
      already_sent_count: alreadySentCount,
      skipped_count: skippedCount,
      failed_count: failures.length,
      failures: failures.map(({ to, error }) => ({ to, error })),
    });
  } catch (error) {
    console.error("Club report batch failed", error);
    return json({ error: error instanceof Error ? error.message : "Unknown error" }, 500);
  }
}
