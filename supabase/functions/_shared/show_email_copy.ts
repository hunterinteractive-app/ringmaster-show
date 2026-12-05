import type { SupabaseClient } from "npm:@supabase/supabase-js@2.110.2";

type EmailCopyKind = "closeout_reports" | "checkin_sheets";

const closeoutReports = new Set([
  "arba_report",
  "exhibitor_report",
  "legs",
  "leg_report",
  "sweepstakes_report",
  "breed_results_detail_report",
  "sweepstakes_json_export",
  "details_by_breed",
  "exh_by_breed",
  "best_display_report",
]);

export function isCloseoutReportPackage(reportNames: string[]): boolean {
  return reportNames.length > 0 &&
    reportNames.every((name) => closeoutReports.has(name));
}

export async function loadShowCopyAddress(
  client: SupabaseClient,
  showId: string,
  kind: EmailCopyKind,
): Promise<string | null> {
  const { data, error } = await client.from("show_email_copy_preferences")
    .select("email").eq("show_id", showId).eq("kind", kind).maybeSingle();
  if (error) {
    throw new Error("Could not load the show's email copy preference.");
  }
  return data?.email ?? null;
}

export function showCopyRecipients(
  address: string | null,
  recipients: string[],
): string[] | undefined {
  const email = address?.trim();
  if (
    !email || email.length > 254 ||
    !/^[^\s@,;<>]+@[^\s@,;<>]+\.[^\s@,;<>]+$/.test(email)
  ) {
    return undefined;
  }
  return recipients.some((to) => to.toLowerCase() === email.toLowerCase())
    ? undefined
    : [email];
}
