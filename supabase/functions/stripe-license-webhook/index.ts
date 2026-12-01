/// <reference lib="deno.ns" />

import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import Stripe from "npm:stripe@14.25.0";
import { createClient } from "npm:@supabase/supabase-js@2.110.2";
import {
  isCompletedLicenseCheckoutEvent,
  isCompletedSuccessfulLicensePurchase,
  normalizeSecretaryEmail,
  sendLicensePurchaseEmail,
} from "../_shared/license_purchase_email.ts";
import { conventionFulfillmentParams } from "../_shared/convention_sale.ts";
import { findLicenseUserByEmail } from "../_shared/license_user_lookup.ts";
import { licensePaymentLink, purchasedLicenseQuantity } from "./payment_links.ts";

const stripe = new Stripe(Deno.env.get("STRIPE_SECRET_KEY") ?? "", {
  apiVersion: "2023-10-16" as Stripe.LatestApiVersion,
});

type AdminClient = ReturnType<typeof createClient<any>>;
type ProcessedLicensePurchase = {
  secretary_email: string;
  matched_user_id: string | null;
  matched_plan: string | null;
};

function getCustomFieldValue(
  customFields: Stripe.Checkout.Session.CustomField[] | null | undefined,
  possibleKeys: string[],
  possibleLabels: string[],
): string | null {
  const normalizedKeys = possibleKeys.map((v) => v.trim().toLowerCase());
  const normalizedLabels = possibleLabels.map((v) => v.trim().toLowerCase());

  const field = (customFields ?? []).find((item) => {
    const key = (item?.key ?? "").toString().trim().toLowerCase();
    const label = (item?.label?.custom ?? "").toString().trim().toLowerCase();

    return normalizedKeys.includes(key) || normalizedLabels.includes(label);
  });

  return field?.text?.value?.trim() || null;
}

serve(async (req) => {
  if (req.method !== "POST") {
    return new Response("Method not allowed", { status: 405 });
  }

  const signature = req.headers.get("stripe-signature");
  if (!signature) {
    console.error("Missing stripe-signature header");
    return new Response("Missing stripe-signature header", { status: 400 });
  }

  const webhookSecretRaw = Deno.env.get("STRIPE_LICENSE_WEBHOOK_SECRET");
  if (!webhookSecretRaw) {
    console.error("Missing STRIPE_LICENSE_WEBHOOK_SECRET");
    return new Response("Missing STRIPE_LICENSE_WEBHOOK_SECRET", {
      status: 500,
    });
  }

  const webhookSecret = webhookSecretRaw.trim();

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");

  if (!supabaseUrl || !serviceRoleKey) {
    console.error("Missing Supabase env vars");
    return new Response("Missing Supabase env vars", { status: 500 });
  }

  const body = await req.text();

  let event: Stripe.Event;
  try {
    event = await stripe.webhooks.constructEventAsync(
      body,
      signature,
      webhookSecret,
    );
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    console.error("Webhook signature verification failed:", message);
    return new Response(`Webhook Error: ${message}`, { status: 400 });
  }

  console.log("Webhook received:", event.type);

  if (!isCompletedLicenseCheckoutEvent(event.type)) {
    return new Response("ok", { status: 200 });
  }

  const session = event.data.object as Stripe.Checkout.Session;
  const supabase = createClient(supabaseUrl, serviceRoleKey);

  const fullSession = await stripe.checkout.sessions.retrieve(session.id, {
    expand: ["line_items"],
  });

  if (
    !isCompletedSuccessfulLicensePurchase(
      fullSession.status,
      fullSession.payment_status,
    )
  ) {
    console.log("Ignoring incomplete or unpaid license checkout", {
      eventId: event.id,
      sessionId: fullSession.id,
      status: fullSession.status,
      paymentStatus: fullSession.payment_status,
    });
    return new Response("Ignored incomplete purchase", { status: 200 });
  }

  if (fullSession.metadata?.convention_claim_id) {
    let params;
    try {
      params = conventionFulfillmentParams(fullSession);
    } catch {
      console.error('Invalid convention payment', { sessionId: session.id });
      return new Response('Invalid convention payment', { status: 400 });
    }
    try {
      const rpc = fullSession.metadata?.convention_recipient === 'secretary'
        ? 'convention_sale_fulfill_secretary' : 'convention_sale_fulfill';
      const { data: purchase, error } = await supabase.rpc(rpc, params);
      if (error || !purchase) {
        console.error('Convention fulfillment failed', { sessionId: session.id, code: error?.code });
        return new Response('Convention fulfillment unavailable', { status: 500 });
      }
      await deliverPurchaseEmail({
        supabase, eventId: event.id, sessionId: session.id,
        secretaryEmail: purchase.email, secretaryName: purchase.secretary_name ?? null,
        matchedUserId: purchase.user_id, matchedPlan: purchase.plan,
        pendingAccount: purchase.recipient_pending === true,
        completedAt: new Date(event.created * 1000).toISOString(),
        offerSummary: purchase.recipient_pending
          ? purchase.plan === 'unlimited'
            ? `Your convention purchase reserved ${12 + purchase.bonus_months} months of unlimited access, including ${purchase.bonus_months} bonus months.`
            : `Your convention purchase reserved ${(purchase.plan === 'single_show' ? 1 : 4) + purchase.bonus_tokens} tokens, including ${purchase.bonus_tokens} bonus tokens.`
          : purchase.plan === 'unlimited'
          ? purchase.unlimited_expires_at
            ? `Your convention purchase added ${12 + purchase.bonus_months} months of unlimited access, including ${purchase.bonus_months} bonus months. Existing remaining time was preserved.`
            : 'Your convention purchase is complete. Your existing lifetime unlimited access is preserved.'
          : `Your convention purchase added ${(purchase.plan === 'single_show' ? 1 : 4) + purchase.bonus_tokens} tokens to your account, including ${purchase.bonus_tokens} bonus tokens.`,
      });
      return new Response('ok', { status: 200 });
    } catch {
      console.error('Convention fulfillment or receipt unavailable', { sessionId: session.id });
      return new Response('Convention fulfillment or receipt unavailable', { status: 500 });
    }
  }

  const paymentLinkId = typeof fullSession.payment_link === "string"
    ? fullSession.payment_link
    : fullSession.payment_link?.id ?? null;

  const license = licensePaymentLink(paymentLinkId);

  if (!license) {
    console.error("Unknown license payment link", { sessionId: session.id, paymentLinkId });
    return new Response("Unknown license payment link", { status: 400 });
  }

  const customFields = fullSession.custom_fields ?? [];

  const secretaryEmail = normalizeSecretaryEmail(
    getCustomFieldValue(
      customFields,
      ["showsecretaryemail", "show_secretary_email"],
      ["Show Secretary Email"],
    ),
  ) ||
    normalizeSecretaryEmail(fullSession.customer_details?.email) ||
    normalizeSecretaryEmail(fullSession.customer_email);

  const secretaryName = getCustomFieldValue(
    customFields,
    ["showsecretaryname", "show_secretary_name"],
    ["Show Secretary Name"],
  ) || null;

  if (!secretaryEmail) {
    console.error("No secretary email found in session:", session.id);
    return new Response("No secretary email found", { status: 400 });
  }

  const {
    data: existingProcessedSession,
    error: existingProcessedSessionError,
  } = await supabase
    .from("processed_stripe_sessions")
    .select("stripe_session_id,secretary_email,matched_user_id,matched_plan")
    .eq("stripe_session_id", session.id)
    .maybeSingle();

  if (existingProcessedSessionError) {
    console.error(
      "Error checking processed_stripe_sessions for duplicate session:",
      existingProcessedSessionError,
    );
    return new Response("Failed duplicate check", { status: 500 });
  }

  let purchase: ProcessedLicensePurchase | null = existingProcessedSession;
  if (!purchase) {
    let quantity: number;
    let matchedUser: Awaited<ReturnType<typeof findLicenseUserByEmail>>;
    try {
      const lineItems = fullSession.line_items && !fullSession.line_items.has_more
        ? fullSession.line_items.data
        : await stripe.checkout.sessions.listLineItems(session.id, { limit: 100 })
          .autoPagingToArray({ limit: 100 });
      quantity = purchasedLicenseQuantity(lineItems, license.priceId);
      matchedUser = await findLicenseUserByEmail(supabase.auth.admin, secretaryEmail);
    } catch (error) {
      console.error("Unable to verify license purchase details", {
        sessionId: session.id,
        error,
      });
      return new Response("Unable to verify license purchase", { status: 500 });
    }

    const { data, error } = await supabase.rpc("fulfill_stripe_license_purchase", {
      p_session_id: session.id,
      p_email: secretaryEmail,
      p_secretary_name: secretaryName,
      p_user_id: matchedUser?.id ?? null,
      p_plan: license.plan,
      p_quantity: quantity,
    });
    if (error || !data) {
      console.error("Stripe license fulfillment failed", {
        sessionId: session.id,
        code: error?.code,
      });
      return new Response("Stripe license fulfillment unavailable", { status: 500 });
    }
    purchase = data as ProcessedLicensePurchase;
  }

  await deliverPurchaseEmail({
    supabase,
    eventId: event.id,
    sessionId: session.id,
    secretaryEmail: purchase.secretary_email ?? secretaryEmail,
    secretaryName,
    matchedUserId: purchase.matched_user_id,
    matchedPlan: purchase.matched_plan ?? license.plan,
    completedAt: new Date(event.created * 1000).toISOString(),
  });
  return new Response("ok", { status: 200 });
});

async function deliverPurchaseEmail(args: {
  supabase: AdminClient;
  eventId: string;
  sessionId: string;
  secretaryEmail: string;
  secretaryName: string | null;
  matchedUserId: string | null;
  matchedPlan: string;
  completedAt: string;
  offerSummary?: string;
  pendingAccount?: boolean;
}): Promise<void> {
  const { data, error } = await args.supabase.rpc(
    "claim_license_purchase_email",
    {
      p_provider: "stripe",
      p_provider_event_id: args.eventId,
      p_provider_transaction_id: args.sessionId,
      p_secretary_email: args.secretaryEmail,
      p_matched_user_id: args.matchedUserId,
      p_matched_plan: args.matchedPlan,
      p_purchase_completed_at: args.completedAt,
    },
  );
  if (error) {
    throw new Error(`Failed to claim purchase email: ${error.message}`);
  }

  const claim = data as Record<string, unknown> | null;
  if (claim?.claimed !== true) {
    console.log("License purchase email already claimed", {
      eventId: args.eventId,
      sessionId: args.sessionId,
      emailStatus: claim?.email_status ?? null,
    });
    return;
  }

  const auditId = String(claim.event_id ?? "");
  const emailType = claim.email_type === "welcome" ? "welcome" : "returning";
  try {
    const apiKey = requiredEnv("RESEND_API_KEY");
    const from = requiredEnv("RESEND_FROM_EMAIL");
    const providerMessageId = await sendLicensePurchaseEmail({
      apiKey,
      from,
      to: args.secretaryEmail,
      type: emailType,
      secretaryName: args.secretaryName,
      offerSummary: args.offerSummary,
      pendingAccount: args.pendingAccount,
    });
    const { error: updateError } = await args.supabase
      .from("license_purchase_email_events")
      .update({
        email_status: "sent",
        provider_message_id: providerMessageId,
        email_error: null,
        email_sent_at: new Date().toISOString(),
        updated_at: new Date().toISOString(),
      })
      .eq("id", auditId);
    if (updateError) throw updateError;
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    await args.supabase
      .from("license_purchase_email_events")
      .update({
        email_status: "failed",
        email_error: message.slice(0, 1000),
        updated_at: new Date().toISOString(),
      })
      .eq("id", auditId);
    throw error;
  }
}

function requiredEnv(name: string): string {
  const value = Deno.env.get(name)?.trim();
  if (!value) throw new Error(`Missing server configuration: ${name}`);
  return value;
}
