import type { SupabaseClient } from "npm:@supabase/supabase-js@2.110.2";
import { renderWsgReport, type WsgReport } from "./pdf.ts";

export type WsgSnapshot = WsgReport & { show_id: string; offering_id: string };

const bucketName = "show-files";
// Bump if a change requires regenerating a previously archived result.
const formatVersion = "narbc-2025-09-v1";

function prefix(report: WsgSnapshot): string {
  return `wsg-host-reports/${report.show_id}/${report.offering_id}/`;
}

function canonicalJson(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(canonicalJson);
  if (value === null || typeof value !== "object") return value;
  return Object.fromEntries(
    Object.entries(value).sort(([left], [right]) => left.localeCompare(right))
      .map(([key, child]) => [key, canonicalJson(child)]),
  );
}

async function archivePath(report: WsgSnapshot): Promise<string> {
  const data = new TextEncoder().encode(JSON.stringify(canonicalJson(report)));
  const hash = await crypto.subtle.digest("SHA-256", data);
  const version = Array.from(
    new Uint8Array(hash),
    (byte) => byte.toString(16).padStart(2, "0"),
  ).join("");
  return `${prefix(report)}${formatVersion}-${version}.pdf`;
}

export async function readArchivedWsgReport(
  admin: SupabaseClient,
  report: WsgSnapshot,
  path: string,
): Promise<Uint8Array> {
  if (
    !path.startsWith(prefix(report)) ||
    !/^[a-z0-9-]+\.pdf$/.test(path.slice(prefix(report).length))
  ) {
    throw new Error("The WSG archive path does not match this contest.");
  }
  const { data, error } = await admin.storage.from(bucketName).download(path);
  if (error) throw error;
  return new Uint8Array(await data.arrayBuffer());
}

export async function archiveWsgReport(
  admin: SupabaseClient,
  report: WsgSnapshot,
  template?: Uint8Array,
): Promise<{ bytes: Uint8Array; path: string }> {
  if (!report.published_at) {
    throw new Error("Publish results before archiving the report.");
  }
  const path = await archivePath(report);
  const bucket = admin.storage.from(bucketName);
  if ((await bucket.exists(path)).data) {
    return { path, bytes: await readArchivedWsgReport(admin, report, path) };
  }

  const bytes = await renderWsgReport(report, template);
  const { error } = await bucket.upload(path, bytes, {
    contentType: "application/pdf",
    upsert: false,
  });
  if (error) {
    // The other request may have archived the same snapshot first.
    return { path, bytes: await readArchivedWsgReport(admin, report, path) };
  }
  return { path, bytes };
}
