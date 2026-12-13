import { createClient } from "npm:@supabase/supabase-js@2.110.2";
import { reportAttachmentBase64 } from "../_shared/report_email_files.ts";
import { renderWsgReport, type WsgReport } from "./pdf.ts";
import {
  archiveWsgReport,
  readArchivedWsgReport,
  type WsgSnapshot,
} from "./archive.ts";
import {
  renderWsgCommentCards,
  wsgCommentCards,
  type WsgRegistration,
} from "./comment_cards.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  Response.json(body, { status, headers: cors });
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function filename(report: WsgReport, label = "Host Report") {
  const show = report.show_name.replace(/[^a-z0-9 ._-]/gi, "").trim().slice(
    0,
    90,
  );
  return `${show || "Show"} - NARBC WSG ${label}.pdf`;
}

export async function handleWsgHostReport(
  request: Request,
  template?: Uint8Array,
): Promise<Response> {
  if (request.method === "OPTIONS") {
    return new Response(null, { headers: cors });
  }
  if (request.method !== "POST") {
    return json({ error: "Method not allowed." }, 405);
  }
  const authorization = request.headers.get("Authorization");
  if (!authorization) {
    return json({ error: "Sign in to access this report." }, 401);
  }
  const url = Deno.env.get("SUPABASE_URL")!;
  const caller = createClient(url, Deno.env.get("SUPABASE_ANON_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: authorization } },
  });
  const { data: { user }, error: authError } = await caller.auth.getUser();
  if (authError || !user) {
    return json({ error: "Sign in to access this report." }, 401);
  }

  const body = await request.json().catch(() => null);
  const {
    action,
    show_id: showId,
    offering_id: offeringId,
    expected_recipient: recipient,
    expected_published_at: publishedAt,
  } = body ?? {};
  if (
    !uuid.test(offeringId ?? "") ||
    !["download", "download_sent", "comment_cards", "send_with_club_reports"]
      .includes(action)
  ) {
    return json({ error: "Choose a valid WSG contest and action." }, 400);
  }
  if (
    action === "download" || action === "download_sent" ||
    action === "comment_cards"
  ) {
    const { data, error } = await caller.rpc("get_wsg_host_report", {
      p_offering: offeringId,
    });
    if (error || !data) {
      return json(
        { error: "The WSG report is unavailable." },
        error?.code === "42501" ? 403 : 500,
      );
    }
    try {
      const { sent_archive_path: sentPath, ...report } = data as WsgSnapshot & {
        sent_archive_path: string | null;
      };
      if (action === "comment_cards") {
        const {
          order = "exhibitor",
          category,
          exhibitor_number: exhibitorNumber,
        } = body;
        if (
          !["category", "exhibitor"].includes(order) ||
          (category !== undefined &&
            (typeof category !== "string" || !category.trim())) ||
          (exhibitorNumber !== undefined &&
            (!Number.isSafeInteger(exhibitorNumber) || exhibitorNumber <= 0))
        ) {
          return json(
            { error: "Choose a valid comment card print option." },
            400,
          );
        }
        const { data: registrations, error } = await caller.rpc(
          "get_show_addon_registrations",
          { p_show_id: report.show_id },
        );
        if (error) throw error;
        const cards = wsgCommentCards(
          registrations as WsgRegistration[],
          offeringId,
          { order, category, exhibitorNumber },
        );
        if (!cards.length) {
          return json(
            {
              error: category || exhibitorNumber
                ? "There are no accepted WSG entries for that selection."
                : "There are no accepted WSG entries to print.",
            },
            404,
          );
        }
        const bytes = await renderWsgCommentCards(cards, template);
        return json({
          filename: filename(report, "Comment Cards"),
          pdf: reportAttachmentBase64(bytes),
        });
      }
      const admin = createClient(
        url,
        Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
        {
          auth: { persistSession: false, autoRefreshToken: false },
        },
      );
      if (action === "download_sent" && !sentPath) {
        return json({
          error: "There is no archived sent copy for this contest.",
        }, 404);
      }
      const bytes = action === "download_sent"
        ? await readArchivedWsgReport(admin, report, sentPath!)
        : report.published_at
        ? (await archiveWsgReport(admin, report, template)).bytes
        : await renderWsgReport(report, template);
      return json({
        filename: filename(report),
        pdf: reportAttachmentBase64(bytes),
      });
    } catch (error) {
      console.error("WSG report rendering failed", error);
      return json({
        error: action === "comment_cards"
          ? "Unable to prepare the NARBC comment cards."
          : "Unable to prepare the WSG report PDF.",
      }, 500);
    }
  }

  if (
    !uuid.test(showId ?? "") || typeof recipient !== "string" ||
    typeof publishedAt !== "string" || !Number.isFinite(Date.parse(publishedAt))
  ) {
    return json(
      { error: "Confirm the WSG report recipient and results." },
      400,
    );
  }
  const params = { p_show_id: showId, p_user_id: user.id };
  const [emailPermission, contestPermission] = await Promise.all([
    caller.rpc("user_can_email_reports", params),
    caller.rpc("user_can_manage_show_contests", params),
  ]);
  if (emailPermission.data !== true || contestPermission.data !== true) {
    return json(
      { error: "Show report and contest permissions are required." },
      403,
    );
  }
  const apiKey = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("RESEND_FROM_EMAIL");
  if (!apiKey || !from) {
    return json({ error: "Report email is unavailable." }, 503);
  }

  const admin = createClient(url, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: claim, error: claimError } = await admin.rpc(
    "claim_wsg_host_delivery",
    {
      p_show: showId,
      p_offering: offeringId,
      p_email: recipient,
      p_published_at: publishedAt,
    },
  );
  if (claimError) return json({ error: claimError.message }, 409);
  if (!claim) return json({ skipped: true });

  let messageId: string | null = null;
  let providerRejected = false;
  let attempted = false;
  let archivePath: string | null = null;
  try {
    const report = claim.report as WsgSnapshot;
    const archive = await archiveWsgReport(admin, report, template);
    archivePath = archive.path;
    const attachment = reportAttachmentBase64(archive.bytes);
    attempted = true;
    const response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
        "Idempotency-Key": `wsg-host-report/${claim.id}`,
      },
      signal: AbortSignal.timeout(25000),
      body: JSON.stringify({
        from,
        to: [claim.recipient],
        subject: `${report.show_name} - NARBC WSG Host Report`,
        text: "Attached is the Wool, Skein & Garment Host Report.",
        attachments: [{ filename: filename(report), content: attachment }],
      }),
    });
    providerRejected = [400, 401, 403, 422].includes(response.status);
    if (response.ok) {
      const receipt = await response.json();
      if (typeof receipt.id === "string" && receipt.id.length) {
        messageId = receipt.id;
      }
    }
  } catch (error) {
    console.error("WSG email failed", error);
  }
  const { error: finishError } = await admin.rpc("finish_wsg_host_delivery", {
    p_offering: offeringId,
    p_delivery: claim.id,
    p_actor: user.id,
    p_message_id: messageId,
    p_rejected: providerRejected || !attempted,
    p_archive_path: archivePath,
  });
  if (finishError) {
    return json({
      error:
        "The delivery receipt could not be recorded. Retry to recover the same delivery.",
    }, 503);
  }
  if (!messageId) {
    return json({
      error: providerRejected
        ? "The email provider rejected the WSG report. Check the recipient in Manage Contests."
        : "The WSG email could not be confirmed. Retry or verify delivery before marking it sent.",
    }, 502);
  }
  return json({ sent: true });
}
