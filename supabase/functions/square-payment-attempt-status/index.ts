import { assertHouseholdAccess } from "../_shared/household.ts";
import { errorMessage, handleOptions, jsonResponse } from "../_shared/http.ts";
import { authenticatedUser, serviceClient } from "../_shared/supabase.ts";
import {
  loadSquarePaymentAttempt,
  reconcileSquarePayment,
  retrieveSquarePaymentForAttempt,
} from "../_shared/square_payment_reconciler.ts";

const attemptFields =
  "id,cart_id,provider,attempt_status,failure_code,failure_message,provider_payment_id,metadata";
const pendingStatuses = ["created", "pending", "processing"];

function isSubmittedPaidCart(cart: {
  status: unknown;
  payment_status: unknown;
  completed_payment_session_id: unknown;
}): boolean {
  return cart.status === "submitted" && cart.payment_status === "paid" &&
    cart.completed_payment_session_id != null;
}

Deno.serve(async (request: Request) => {
  const options = handleOptions(request);
  if (options) return options;
  if (request.method !== "POST") {
    return jsonResponse({ error: "Method not allowed." }, 405);
  }

  try {
    const body = await request.json() as {
      cart_id?: string;
      payment_session_id?: string;
      reconcile_if_pending?: boolean;
    };
    const cartId = body.cart_id?.trim() ?? "";
    const paymentSessionId = body.payment_session_id?.trim() ?? "";
    if (!cartId || !paymentSessionId) {
      return jsonResponse(
        { error: "cart_id and payment_session_id are required." },
        400,
      );
    }
    const { client: actorClient } = await authenticatedUser(request);
    const admin = serviceClient();
    let { data: cart, error: cartError } = await admin.from("entry_carts")
      .select(
        "id,show_id,user_id,status,payment_status,completed_payment_session_id",
      )
      .eq("id", cartId).maybeSingle();
    if (cartError || !cart) {
      throw new Error("You do not have access to this payment attempt.");
    }
    await assertHouseholdAccess(actorClient, String(cart.user_id));
    let { data: attempt, error: attemptError } = await admin
      .from("show_payment_sessions")
      .select(attemptFields)
      .eq("id", paymentSessionId)
      .eq("cart_id", cartId)
      .eq("provider", "square")
      .maybeSingle();
    if (attemptError || !attempt) {
      throw new Error("Square payment attempt not found.");
    }
    let reconciliationAttempted = false;
    if (
      body.reconcile_if_pending === true &&
      !isSubmittedPaidCart(cart) &&
      pendingStatuses.includes(String(attempt.attempt_status))
    ) {
      reconciliationAttempted = true;
      try {
        const savedAttempt = await loadSquarePaymentAttempt(
          admin,
          paymentSessionId,
        );
        const lookup = await retrieveSquarePaymentForAttempt(
          admin,
          savedAttempt,
        );
        if (
          lookup &&
          String(lookup.payment.status ?? "").toUpperCase() === "COMPLETED"
        ) {
          await reconcileSquarePayment(admin, {
            attempt: savedAttempt,
            payment: lookup.payment,
            authorization: lookup.authorization,
            requireCompleted: true,
          });
          ({ data: cart, error: cartError } = await admin.from("entry_carts")
            .select(
              "id,show_id,user_id,status,payment_status,completed_payment_session_id",
            )
            .eq("id", cartId).maybeSingle());
          ({ data: attempt, error: attemptError } = await admin
            .from("show_payment_sessions")
            .select(attemptFields)
            .eq("id", paymentSessionId).eq("cart_id", cartId)
            .eq("provider", "square").maybeSingle());
          if (cartError || attemptError || !cart || !attempt) {
            throw new Error("Reconciled payment status could not be loaded.");
          }
        }
      } catch (error) {
        console.warn("Square pending payment reconciliation did not complete", {
          paymentSessionId,
          error: errorMessage(error).slice(0, 300),
        });
      }
    }
    if (!cart || !attempt) {
      throw new Error("Square payment status could not be loaded.");
    }
    const currentCart = cart;
    const currentAttempt = attempt;
    const { data: show } = await admin.from("shows").select("name")
      .eq("id", currentCart.show_id).maybeSingle();

    const metadata = currentAttempt.metadata &&
        typeof currentAttempt.metadata === "object"
      ? currentAttempt.metadata as Record<string, unknown>
      : {};
    const status = String(currentAttempt.attempt_status);
    const finalized = isSubmittedPaidCart(currentCart);
    // Older webhook versions marked the checkout failed when only a single
    // tender failed. A return to one of those orders must not invite repayment.
    const needsReview = ["square_failed", "square_canceled"].includes(
      String(currentAttempt.failure_code),
    );
    return jsonResponse({
      payment_session_id: currentAttempt.id,
      show_id: currentCart.show_id,
      show_name: String(show?.name ?? "Show"),
      status,
      reconciliation_attempted: reconciliationAttempted,
      finalized,
      pending: !finalized && pendingStatuses.includes(status),
      terminal: !finalized && !needsReview &&
        ["failed", "cancelled", "expired", "superseded"].includes(status),
      failure_message: status === "failed" || status === "cancelled"
        ? String(currentAttempt.failure_message ?? "")
        : null,
      application_fee_sent_to_provider:
        metadata.application_fee_sent_to_provider === true,
      application_fee_test_limitation:
        metadata.application_fee_test_limitation ?? null,
    });
  } catch (error) {
    return jsonResponse(
      { error: errorMessage(error) },
      errorMessage(error) === "Authentication required." ? 401 : 400,
    );
  }
});
