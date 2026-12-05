// supabase/functions/send-exhibitor-report-email/index.ts

import {
  createClient,
  type SupabaseClient,
} from "npm:@supabase/supabase-js@2.110.2";
import {
  isCloseoutReportPackage,
  loadShowCopyAddress,
  showCopyRecipients,
} from "../_shared/show_email_copy.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

type SendExhibitorReportEmailBody = {
  show_id: string;
  artifact_ids: string[];
  to: string | string[];
  subject?: string;
  message?: string;
  reply_to?: string;
  allow_legs?: boolean;
};

type ReportArtifactRow = {
  id: string;
  show_id: string;
  report_name: string;
  file_name: string | null;
  artifact_status: string;
  storage_bucket: string | null;
  storage_path: string | null;
  generated_at: string | null;
  metadata?: Record<string, unknown> | null;
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return json({ error: "Method not allowed" }, 405);
  }

  try {
    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const supabaseAnonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const supabaseServiceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ??
      "";
    const resendApiKey = Deno.env.get("RESEND_API_KEY") ?? "";
    const resendFromEmail = Deno.env.get("RESEND_FROM_EMAIL") ?? "";

    if (
      !supabaseUrl ||
      !supabaseAnonKey ||
      !supabaseServiceRoleKey ||
      !resendApiKey ||
      !resendFromEmail
    ) {
      return json(
        {
          error:
            "Missing required environment variables: SUPABASE_URL, SUPABASE_ANON_KEY, SUPABASE_SERVICE_ROLE_KEY, RESEND_API_KEY, RESEND_FROM_EMAIL",
        },
        500,
      );
    }

    const authHeader = req.headers.get("Authorization") ?? "";

    const userClient = createClient(supabaseUrl, supabaseAnonKey, {
      global: { headers: { Authorization: authHeader } },
    });

    const adminClient = createClient(supabaseUrl, supabaseServiceRoleKey);

    const {
      data: { user },
      error: userError,
    } = await userClient.auth.getUser();

    if (userError || !user) {
      return json({ error: "Unauthorized" }, 401);
    }

    const body = (await req.json()) as SendExhibitorReportEmailBody;

    const showId = body.show_id?.trim();
    const artifactIds = Array.isArray(body.artifact_ids)
      ? body.artifact_ids.map((x) => x?.trim()).filter(Boolean)
      : [];
    const rawTo = body.to;
    const subjectOverride = body.subject?.trim();
    const message = body.message?.trim() ?? "";
    const requestedReplyTo = body.reply_to?.trim();

    const allowLegs = true;

    if (!showId) return json({ error: "show_id is required" }, 400);

    if (artifactIds.length === 0) {
      return json({ error: "artifact_ids is required" }, 400);
    }

    if (!rawTo || (Array.isArray(rawTo) && rawTo.length === 0)) {
      return json({ error: "to is required" }, 400);
    }

    const recipients = emailList(rawTo);

    if (!recipients) {
      return json({ error: "No valid recipient emails supplied" }, 400);
    }

    const { data: roleRows, error: roleError } = await adminClient
      .from("role_assignments")
      .select("role")
      .eq("user_id", user.id)
      .eq("show_id", showId);

    if (roleError) {
      return json({ error: `Role lookup failed: ${roleError.message}` }, 500);
    }

    const allowedRoles = new Set([
      "super_admin",
      "admin",
      "superintendent",
      "reporting_clerk",
    ]);

    const hasShowRole = (roleRows ?? []).some((r) =>
      allowedRoles.has((r.role ?? "").toString())
    );

    const hasGlobalSuperAdmin = await userIsGlobalSuperAdmin(
      adminClient,
      user.id,
    );

    const canSend = hasShowRole || hasGlobalSuperAdmin;

    if (!canSend) {
      return json(
        {
          error:
            "You do not have permission to email exhibitor reports for this show.",
        },
        403,
      );
    }

    const { data: artifactRows, error: artifactError } = await adminClient
      .from("show_report_artifacts")
      .select(`
        id,
        show_id,
        report_name,
        file_name,
        artifact_status,
        storage_bucket,
        storage_path,
        generated_at,
        metadata
      `)
      .eq("show_id", showId)
      .in("id", artifactIds);

    if (artifactError) {
      return json(
        { error: `Artifact lookup failed: ${artifactError.message}` },
        500,
      );
    }

    const artifacts = (artifactRows ?? []) as ReportArtifactRow[];

    if (artifacts.length === 0) {
      return json({ error: "No report artifacts found." }, 404);
    }

    const foundIds = new Set(artifacts.map((a) => a.id));
    const missingIds = artifactIds.filter((id) => !foundIds.has(id));

    if (missingIds.length > 0) {
      return json(
        { error: `Some artifacts were not found: ${missingIds.join(", ")}` },
        404,
      );
    }

    const includesLegs = artifacts.some(
      (a) => a.report_name === "legs" || a.report_name === "leg_report",
    );

    for (const artifact of artifacts) {
      if (artifact.artifact_status !== "generated") {
        return json(
          { error: `Artifact ${artifact.id} is not generated yet.` },
          400,
        );
      }

      if (!artifact.storage_bucket || !artifact.storage_path) {
        return json(
          { error: `Artifact ${artifact.id} has no storage location.` },
          400,
        );
      }
    }

    const { data: showRow, error: showError } = await adminClient
      .from("shows")
      .select("id, name, owner_user_id, secretary_email")
      .eq("id", showId)
      .single();

    if (showError || !showRow) {
      return json({ error: "Show not found." }, 404);
    }

    const replyTo = await replyToForShow(
      adminClient,
      showId,
      requestedReplyTo,
    );

    const replyToList = emailList(replyTo);

    const copyEmail = isCloseoutReportPackage(artifacts.map((artifact) =>
        artifact.report_name
      ))
      ? await loadShowCopyAddress(adminClient, showId, "closeout_reports")
      : null;
    const bccList = showCopyRecipients(copyEmail, recipients);

    const attachments: Array<{ filename: string; content: string }> = [];

    for (const artifact of artifacts) {
      const { data: fileBytes, error: fileError } = await adminClient.storage
        .from(artifact.storage_bucket!)
        .download(artifact.storage_path!);

      if (fileError || !fileBytes) {
        return json(
          {
            error: `Failed to download report file ${artifact.id}: ${
              fileError?.message ?? "unknown error"
            }`,
          },
          500,
        );
      }

      const arrayBuffer = await fileBytes.arrayBuffer();
      const base64Content = toBase64(new Uint8Array(arrayBuffer));
      const fileName = artifact.file_name?.trim() ||
        `${artifact.report_name}.pdf`;

      attachments.push({
        filename: fileName,
        content: base64Content,
      });
    }

    const artifactList = artifacts.map((artifact) => {
      const meta = artifact.metadata ?? {};
      const reportLabel = friendlyReportName(artifact.report_name);
      const exhibitorName = (meta["exhibitor_name"] ?? "").toString().trim();

      return {
        reportLabel,
        exhibitorName,
        display: reportLabel,
      };
    });

    const exhibitorNames = [
      ...new Set(
        artifactList
          .map((a) => a.exhibitorName)
          .filter((x) => x.length > 0),
      ),
    ];

    const exhibitorName = exhibitorNames.length > 0
      ? exhibitorNames[0]
      : "Exhibitor";

    const fileListHtml = artifactList
      .map((a) => `<li>${escapeHtml(a.display)}</li>`)
      .join("");

    const hasLegs = includesLegs;

    const hasExhibitorReport = artifacts.some(
      (a) => a.report_name === "exhibitor_report",
    );

    const subject = subjectOverride ||
      `${showRow.name} - Exhibitor Report${hasLegs ? " and Legs" : ""}`;

    const attachmentText = hasExhibitorReport && hasLegs
      ? "are your exhibitor report and leg certificates"
      : hasExhibitorReport
      ? "is your exhibitor report"
      : hasLegs
      ? "are your leg certificates"
      : "are your reports";

    const legsDeferredNotice = "";

    const html = `
      <div style="font-family: Arial, sans-serif; line-height: 1.5; color: #1f2937;">
        <p>Hello ${escapeHtml(exhibitorName)},</p>

        <p>
          Attached ${attachmentText}
          from <strong>${escapeHtml(showRow.name)}</strong>.
        </p>

        <p><strong>Included attachments:</strong></p>
        <ul>
          ${fileListHtml}
        </ul>

        ${legsDeferredNotice}

        ${
      message
        ? `<div style="margin: 12px 0; white-space: pre-wrap;">${
          escapeHtml(message)
        }</div>`
        : ""
    }

        <p>
          Thank you for exhibiting with RingMaster Show.
        </p>

        <p>
          Sincerely,<br>
          RingMaster Show
        </p>
      </div>
    `;

    const resendPayload: Record<string, unknown> = {
      from: resendFromEmail,
      to: recipients,
      subject,
      html,
      attachments,
    };

    if (replyToList) {
      resendPayload.reply_to = replyToList;
    }

    if (bccList) {
      resendPayload.bcc = bccList;
    }

    console.log("Sending exhibitor report email", {
      show_id: showId,
      to: resendPayload.to,
      subject: resendPayload.subject,
      reply_to: resendPayload.reply_to,
      bcc: resendPayload.bcc,
      artifact_count: artifacts.length,
    });

    const { response: resendResp, data: resendJson } = await sendWithRetry(
      resendApiKey,
      resendPayload,
    );

    let deliveryStatus = "sent";
    let deliveryError: string | null = null;
    let providerMessageId: string | null = null;

    if (!resendResp.ok) {
      deliveryStatus = "failed";
      deliveryError = JSON.stringify(resendJson);

      console.error("Resend exhibitor report email failed", {
        status: resendResp.status,
        data: resendJson,
        to: resendPayload.to,
        reply_to: resendPayload.reply_to,
        bcc: resendPayload.bcc,
      });
    } else {
      providerMessageId = resendJson &&
          typeof resendJson === "object" &&
          "id" in resendJson
        ? String((resendJson as { id?: unknown }).id ?? "")
        : null;

      if (providerMessageId === "") {
        providerMessageId = null;
      }

      console.log("Resend exhibitor report email sent", {
        status: resendResp.status,
        id: providerMessageId,
        to: resendPayload.to,
        reply_to: resendPayload.reply_to,
        bcc: resendPayload.bcc,
      });
    }

    const { error: logError } = await adminClient
      .from("show_email_deliveries")
      .insert(
        artifacts.map((artifact) => ({
          show_id: showId,
          artifact_id: artifact.id,
          report_name: artifact.report_name,
          recipient_email: recipients.join(", "),
          recipient_name: exhibitorName,
          subject,
          delivery_type: hasLegs ? "exhibitor_legs" : "exhibitor_reports",
          delivery_status: deliveryStatus,
          provider_message: providerMessageId,
          error_message: deliveryError,
          sent_at: deliveryStatus === "sent" ? new Date().toISOString() : null,
        })),
      );

    if (logError) {
      console.error("Email log insert failed:", logError);
    }

    if (!resendResp.ok) {
      return json(
        {
          error: "Email send failed",
          details: resendJson,
        },
        500,
      );
    }

    return json({
      ok: true,
      message: hasLegs ? "Leg email sent." : "Exhibitor report email sent.",
      provider_message_id: providerMessageId,
      artifact_count: artifacts.length,
      reply_to: resendPayload.reply_to ?? null,
      bcc: resendPayload.bcc ?? null,
    });
  } catch (err) {
    console.error(err);
    return json(
      {
        error: err instanceof Error ? err.message : "Unknown error",
      },
      500,
    );
  }
});

function cleanEmail(value: unknown): string {
  const email = (value ?? "").toString().trim();
  return email.includes("@") ? email : "";
}

function emailList(value: unknown): string[] | undefined {
  if (!value) return undefined;

  const values = Array.isArray(value) ? value : String(value).split(",");

  const emails = values
    .map((v) => cleanEmail(v))
    .filter(Boolean);

  return emails.length > 0 ? emails : undefined;
}

async function replyToForShow(
  adminClient: SupabaseClient,
  showId: string,
  requestedReplyTo?: string,
): Promise<string> {
  const manualReplyTo = cleanEmail(requestedReplyTo);
  if (manualReplyTo) return manualReplyTo;

  const { data: show, error: showError } = await adminClient
    .from("shows")
    .select("id, owner_user_id, secretary_email")
    .eq("id", showId)
    .maybeSingle();

  if (showError) {
    console.warn(`Could not load show reply-to info: ${showError.message}`);
    return "";
  }

  // Prefer the show secretary for exhibitor report replies.
  const secretaryEmail = cleanEmail(show?.secretary_email);
  if (secretaryEmail) {
    return secretaryEmail;
  }

  // Fallback to show owner's auth email.
  const ownerUserId = (show?.owner_user_id ?? "").toString().trim();

  if (ownerUserId) {
    const { data, error } = await adminClient.auth.admin.getUserById(
      ownerUserId,
    );

    if (!error) {
      const ownerEmail = cleanEmail(data?.user?.email);
      if (ownerEmail) return ownerEmail;
    }

    console.warn(
      `Could not load owner email for show ${showId}: ${
        error?.message ?? "Unknown error"
      }`,
    );
  }

  return "";
}

async function sendWithRetry(
  resendApiKey: string,
  resendPayload: Record<string, unknown>,
): Promise<{ response: Response; data: unknown }> {
  let lastError: unknown;

  for (let attempt = 1; attempt <= 3; attempt++) {
    try {
      const response = await fetch("https://api.resend.com/emails", {
        method: "POST",
        headers: {
          Authorization: `Bearer ${resendApiKey}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify(resendPayload),
      });

      let data: unknown = null;

      try {
        data = await response.json();
      } catch {
        data = { error: "Unable to read Resend response body." };
      }

      if (response.ok) {
        return { response, data };
      }

      // Retry temporary provider/server/rate-limit errors.
      if (![408, 409, 425, 429, 500, 502, 503, 504].includes(response.status)) {
        return { response, data };
      }

      lastError = data;
    } catch (error) {
      lastError = error;
    }

    await new Promise((resolve) => setTimeout(resolve, attempt * 1500));
  }

  throw lastError instanceof Error ? lastError : new Error(
    `Resend send failed after retries: ${JSON.stringify(lastError)}`,
  );
}

async function userIsGlobalSuperAdmin(
  adminClient: SupabaseClient,
  userId: string,
): Promise<boolean> {
  const cleanUserId = (userId ?? "").toString().trim();
  if (!cleanUserId) return false;

  const { data, error } = await adminClient
    .from("role_assignments")
    .select("id")
    .eq("user_id", cleanUserId)
    .eq("role", "super_admin")
    .limit(1);

  if (error) {
    console.warn(`Global super admin lookup failed: ${error.message}`);
    return false;
  }

  return (data ?? []).length > 0;
}

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
    },
  });
}

function toBase64(bytes: Uint8Array): string {
  let binary = "";
  const chunkSize = 0x8000;

  for (let i = 0; i < bytes.length; i += chunkSize) {
    const chunk = bytes.subarray(i, i + chunkSize);
    binary += String.fromCharCode(...chunk);
  }

  return btoa(binary);
}

function friendlyReportName(key: string): string {
  switch (key) {
    case "arba_report":
      return "ARBA Report";
    case "exhibitor_report":
      return "Exhibitor Report";
    case "legs":
    case "leg_report":
      return "Leg Certificates";
    case "sweepstakes_report":
      return "Sweepstakes Report";
    case "breed_results_detail_report":
      return "Breed Results Detail Report";
    default:
      return key
        .split("_")
        .map((w) => (w ? w[0].toUpperCase() + w.slice(1) : w))
        .join(" ");
  }
}

function escapeHtml(input: string): string {
  return input
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}
