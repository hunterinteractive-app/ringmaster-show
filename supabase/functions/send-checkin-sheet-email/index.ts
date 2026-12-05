import { createClient } from "npm:@supabase/supabase-js@2.110.2";
import {
  loadShowCopyAddress,
  showCopyRecipients,
} from "../_shared/show_email_copy.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const supabase = createClient(
  Deno.env.get("SUPABASE_URL") ?? "",
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
);

function cleanEmail(value: unknown): string {
  return (value ?? "").toString().trim();
}

function isValidEmail(email: string): boolean {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim());
}

function emailList(value: unknown): string[] {
  if (!value) return [];

  const values = Array.isArray(value) ? value : String(value).split(/[;,]/);

  return values
    .map((v) => cleanEmail(v))
    .filter((email) => email.length > 0);
}

function validEmailList(value: unknown): {
  valid: string[];
  invalid: string[];
} {
  const emails = emailList(value);

  const valid: string[] = [];
  const invalid: string[] = [];

  for (const email of emails) {
    if (isValidEmail(email)) {
      valid.push(email);
    } else {
      invalid.push(email);
    }
  }

  return { valid, invalid };
}

async function replyToForShow(showId: string): Promise<string> {
  if (!showId) return "";

  const { data: show, error: showError } = await supabase
    .from("shows")
    .select("id, owner_user_id, secretary_email")
    .eq("id", showId)
    .maybeSingle();

  if (showError) {
    console.warn(`Could not load show for reply-to: ${showError.message}`);
    return "";
  }

  const secretaryEmail = cleanEmail(show?.secretary_email);
  if (isValidEmail(secretaryEmail)) {
    return secretaryEmail;
  }

  const ownerUserId = (show?.owner_user_id ?? "").toString().trim();

  if (ownerUserId) {
    const { data, error } = await supabase.auth.admin.getUserById(ownerUserId);

    if (!error) {
      const ownerEmail = cleanEmail(data?.user?.email);
      if (isValidEmail(ownerEmail)) return ownerEmail;
    }

    console.warn(
      `Could not load owner email for show ${showId}: ${
        error?.message ?? "Unknown error"
      }`,
    );
  }

  return "";
}

function jsonError(error: string, status: number): Response {
  return Response.json({ ok: false, error }, { status, headers: corsHeaders });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") return jsonError("Method not allowed", 405);

  try {
    const authorization = req.headers.get("Authorization");
    if (!authorization) return jsonError("Unauthorized", 401);
    const caller = createClient(
      Deno.env.get("SUPABASE_URL") ?? "",
      Deno.env.get("SUPABASE_ANON_KEY") ?? "",
      { global: { headers: { Authorization: authorization } } },
    );
    const { data: { user }, error: authError } = await caller.auth.getUser();
    if (authError || !user) return jsonError("Unauthorized", 401);

    const body = await req.json();

    const {
      show_id,
      show_name,
      exhibitor_name,
      to_email,
      filename,
      pdf_base64,
      reply_to,
    } = body;

    const showId = typeof show_id === "string" ? show_id.trim() : "";
    if (!showId) return jsonError("show_id is required", 400);
    const { data: canEmail, error: permissionError } = await supabase.rpc(
      "user_can_email_reports",
      { p_show_id: showId, p_user_id: user.id },
    );
    if (permissionError) {
      return jsonError("Unable to verify email permissions", 500);
    }
    if (canEmail !== true) {
      return jsonError(
        "You do not have permission to email check-in sheets for this show.",
        403,
      );
    }

    const recipientCheck = validEmailList(to_email);
    const recipientList = recipientCheck.valid;

    if (recipientCheck.invalid.length > 0 || recipientList.length === 0) {
      const invalidEmails = recipientCheck.invalid.length > 0
        ? recipientCheck.invalid
        : [String(to_email ?? "")];

      console.warn("Skipping check-in sheet email due to invalid recipient", {
        show_id,
        exhibitor_name,
        to_email,
        invalid_emails: invalidEmails,
      });

      return new Response(
        JSON.stringify({
          ok: false,
          skipped: true,
          error: "Invalid recipient email",
          exhibitor_name,
          invalid_emails: invalidEmails,
        }),
        {
          status: 422,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
          },
        },
      );
    }

    if (!pdf_base64) {
      return new Response(
        JSON.stringify({ ok: false, error: "Missing PDF attachment" }),
        {
          status: 400,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
          },
        },
      );
    }

    const resendApiKey = Deno.env.get("RESEND_API_KEY");

    if (!resendApiKey) {
      return new Response(
        JSON.stringify({ ok: false, error: "Missing RESEND_API_KEY secret" }),
        {
          status: 500,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
          },
        },
      );
    }

    const resolvedReplyTo = cleanEmail(reply_to) ||
      await replyToForShow(showId);

    const replyToCheck = validEmailList(resolvedReplyTo);
    const replyToList = replyToCheck.valid.length > 0
      ? replyToCheck.valid
      : undefined;

    const { data: show, error: showError } = await supabase.from("shows")
      .select("auto_email_checkin_sheets").eq("id", showId).maybeSingle();
    if (showError) return jsonError("Unable to load show settings", 500);
    if (!show) return jsonError("Show not found", 404);
    const copyEmail = show.auto_email_checkin_sheets
      ? await loadShowCopyAddress(supabase, showId, "checkin_sheets")
      : null;
    const bccList = showCopyRecipients(copyEmail, recipientList);

    const payload: Record<string, unknown> = {
      from: "RingMaster Show <noreply@ringmasterone.com>",
      to: recipientList,
      subject: `${show_name} Check-In Sheet`,
      html: `
        <h2>${show_name}</h2>
        <p>Hello ${exhibitor_name},</p>
        <p>Your check-in sheet is attached.</p>
        <p>Please review it before arriving at the show.</p>
        <p>If anything needs corrected, please reply to this email or contact the show secretary.</p>
        <p>Thank you,<br>RingMaster Show</p>
      `,
      attachments: [
        {
          filename,
          content: pdf_base64,
        },
      ],
    };

    if (replyToList) {
      payload.reply_to = replyToList;
    }

    if (bccList) {
      payload.bcc = bccList;
    }

    console.log("Sending check-in sheet email", {
      show_id,
      exhibitor_name,
      to: payload.to,
      subject: payload.subject,
      reply_to: payload.reply_to,
      bcc: payload.bcc,
      filename,
    });

    const resendResponse = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${resendApiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(payload),
    });

    const data = await resendResponse.json();

    if (!resendResponse.ok) {
      console.error("Resend check-in sheet failed", {
        status: resendResponse.status,
        data,
        show_id,
        exhibitor_name,
        to: payload.to,
        reply_to: payload.reply_to,
        bcc: payload.bcc,
      });

      return new Response(
        JSON.stringify({
          ok: false,
          skipped: false,
          error: data?.message ?? "Resend failed",
          resend_status: resendResponse.status,
          exhibitor_name,
          to: payload.to,
          data,
        }),
        {
          status: resendResponse.status,
          headers: {
            ...corsHeaders,
            "Content-Type": "application/json",
          },
        },
      );
    }

    console.log("Resend check-in sheet sent", {
      status: resendResponse.status,
      id: data?.id,
      show_id,
      exhibitor_name,
      to: payload.to,
      reply_to: payload.reply_to,
      bcc: payload.bcc,
    });

    return new Response(
      JSON.stringify({
        ok: true,
        data,
        exhibitor_name,
        to: payload.to,
        reply_to: payload.reply_to,
        bcc: payload.bcc,
      }),
      {
        status: 200,
        headers: {
          ...corsHeaders,
          "Content-Type": "application/json",
        },
      },
    );
  } catch (e) {
    console.error("send-checkin-sheet-email failed", {
      error: e instanceof Error ? e.message : String(e),
    });

    return new Response(
      JSON.stringify({
        ok: false,
        error: e instanceof Error ? e.message : String(e),
      }),
      {
        status: 500,
        headers: {
          ...corsHeaders,
          "Content-Type": "application/json",
        },
      },
    );
  }
});
