import { handleWsgHostReport } from "./handler.ts";
import type { WsgSnapshot } from "./archive.ts";
import type { WsgRegistration } from "./comment_cards.ts";
import { testCommentCardTemplate, testTemplate } from "./test_template.ts";

const userId = "00000000-0000-4000-8000-000000000001";
const showId = "00000000-0000-4000-8000-000000000002";
const offeringId = "00000000-0000-4000-8000-000000000003";
const deliveryId = "00000000-0000-4000-8000-000000000004";
const recipient = "wsg@example.invalid";
const publishedAt = "2026-12-02T16:00:00Z";
const report: WsgSnapshot = {
  show_id: showId,
  offering_id: offeringId,
  show_name: "Synthetic Angora Show",
  contest_name: "Wool, Skein & Garment",
  host_club: "Example Angora Club",
  location: "Example Hall",
  start_date: "2026-12-02",
  end_date: "2026-12-02",
  published_at: publishedAt,
  sanction_status: "sanctioned",
  due_date: "2027-01-01",
  configured_classes: ["Wool A1"],
  entries: [],
};

Deno.test("download and automatic club delivery produce the same filled PDF", async () => {
  const env = {
    SUPABASE_URL: "https://fixture.invalid",
    SUPABASE_ANON_KEY: "synthetic-client-key",
    SUPABASE_SERVICE_ROLE_KEY: "synthetic-server-key",
    RESEND_API_KEY: "synthetic-provider-key",
    RESEND_FROM_EMAIL: "reports@example.invalid",
  };
  const previousEnv = Object.fromEntries(
    Object.keys(env).map((key) => [key, Deno.env.get(key)]),
  );
  const realFetch = globalThis.fetch;
  const providerCalls: Request[] = [];
  const archived = new Map<string, ArrayBuffer>();
  let uploadCount = 0;
  let sentPath: string | null = null;
  let claimCalls = 0;
  let allowContests = false;
  let registrations: WsgRegistration[] = [];
  let receipt: Record<string, unknown> | null = null;
  const template = await testTemplate();
  try {
    for (const [key, value] of Object.entries(env)) Deno.env.set(key, value);
    globalThis.fetch = async (input, init) => {
      const request = new Request(input, init);
      const url = new URL(request.url);
      if (url.hostname === "api.resend.com") {
        providerCalls.push(request);
        return Promise.resolve(Response.json({ id: "mock-receipt" }));
      }
      if (url.hostname !== "fixture.invalid") {
        throw new Error("Unexpected destination");
      }
      const object = url.pathname.match(
        /^\/storage\/v1\/object\/(?:authenticated\/)?show-files\/(wsg-host-reports\/.+)$/,
      );
      if (object) {
        if (
          request.headers.get("Authorization") !== "Bearer synthetic-server-key"
        ) {
          throw new Error("Archive access must use the authorized server.");
        }
        const path = object[1];
        if (request.method === "HEAD") {
          return new Response(null, { status: archived.has(path) ? 200 : 404 });
        }
        if (request.method === "POST") {
          if (
            archived.has(path) || request.headers.get("x-upsert") !== "false"
          ) {
            throw new Error("An archived report was overwritten.");
          }
          archived.set(path, await request.arrayBuffer());
          uploadCount++;
          return Response.json({ Key: `show-files/${path}` });
        }
        if (request.method === "GET" && archived.has(path)) {
          return new Response(archived.get(path), {
            headers: { "Content-Type": "application/pdf" },
          });
        }
        throw new Error("Unexpected Storage request.");
      }
      switch (url.pathname) {
        case "/auth/v1/user":
          return Promise.resolve(Response.json({ id: userId }));
        case "/rest/v1/rpc/user_can_email_reports":
          return Promise.resolve(Response.json(true));
        case "/rest/v1/rpc/user_can_manage_show_contests":
          return Promise.resolve(Response.json(allowContests));
        case "/rest/v1/rpc/get_wsg_host_report":
          return allowContests
            ? Response.json({ ...report, sent_archive_path: sentPath })
            : Response.json({ code: "42501", message: "Forbidden" }, {
              status: 403,
            });
        case "/rest/v1/rpc/get_show_addon_registrations":
          return request.json().then((body) => {
            if (!allowContests || body.p_show_id !== showId) {
              throw new Error("Unexpected access to contest registrations.");
            }
            return Response.json(registrations);
          });
        case "/rest/v1/rpc/claim_wsg_host_delivery":
          claimCalls++;
          return request.json().then((body) => {
            if (
              body.p_show !== showId || body.p_offering !== offeringId ||
              body.p_email !== recipient || body.p_published_at !== publishedAt
            ) throw new Error("Unexpected delivery confirmation");
            return Response.json({ id: deliveryId, recipient, report });
          });
        case "/rest/v1/rpc/finish_wsg_host_delivery":
          return request.json().then((body) => {
            receipt = body;
            sentPath = body.p_archive_path;
            return new Response(null, { status: 204 });
          });
        default:
          throw new Error(`Unexpected request ${url.pathname}`);
      }
    };
    const invoke = (action: string, pdfTemplate = template) =>
      handleWsgHostReport(
        new Request("https://fixture.invalid/wsg-host-report", {
          method: "POST",
          headers: { Authorization: "Bearer synthetic-token" },
          body: JSON.stringify({
            action,
            show_id: showId,
            offering_id: offeringId,
            expected_recipient: recipient,
            expected_published_at: publishedAt,
            to: "unconfirmed@example.invalid",
          }),
        }),
        pdfTemplate,
      );

    if (
      (await invoke("send_with_club_reports")).status !== 403 || claimCalls ||
      providerCalls.length
    ) {
      throw new Error("A staff member without contest access tried to send.");
    }
    if ((await invoke("comment_cards")).status !== 403) {
      throw new Error(
        "A staff member without contest access could print cards.",
      );
    }
    allowContests = true;
    if ((await invoke("comment_cards")).status !== 404) {
      throw new Error("Empty contests should return a clear message.");
    }
    registrations = [{
      offering_id: offeringId,
      kind: "contest",
      exhibitor_id: userId,
      exhibitor_number: 700,
      approval_status: "accepted",
    }];
    const cards = await (
      await invoke("comment_cards", await testCommentCardTemplate())
    ).json();
    if (
      !cards.pdf?.startsWith("JVBER") ||
      !cards.filename?.endsWith("WSG Comment Cards.pdf") ||
      uploadCount || providerCalls.length
    ) {
      throw new Error(
        "The print action should return a PDF without sending or archiving it.",
      );
    }
    const download = await invoke("download");
    if (!download.ok) throw new Error("The host report download failed.");
    const downloaded = await download.json();
    if (
      !(await invoke("send_with_club_reports")).ok || providerCalls.length !== 1
    ) {
      throw new Error("The confirmed report was not sent.");
    }
    const email = await providerCalls[0].json();
    if (
      email.to[0] !== recipient ||
      !downloaded.pdf.startsWith("JVBER") ||
      email.attachments[0].content !== downloaded.pdf ||
      email.attachments[0].filename !== downloaded.filename ||
      providerCalls[0].headers.get("Idempotency-Key") !==
        `wsg-host-report/${deliveryId}`
    ) {
      throw new Error(
        "The provider request omitted the confirmed recipient or PDF.",
      );
    }
    if (
      (receipt as Record<string, unknown> | null)?.p_message_id !==
        "mock-receipt"
    ) {
      throw new Error("The delivery receipt was not recorded.");
    }
    if (uploadCount !== 1 || !sentPath || !archived.has(sentPath)) {
      throw new Error("Download and email must reuse a single archived copy.");
    }
    report.due_date = "2027-01-02";
    const sentCopy = await (await invoke("download_sent")).json();
    if (sentCopy.pdf !== downloaded.pdf || uploadCount !== 1) {
      throw new Error(
        "The sent download must read the archived attachment even after settings change.",
      );
    }
    allowContests = false;
    if ((await invoke("download_sent")).status !== 403) {
      throw new Error(
        "A staff member without contest access could read the sent copy.",
      );
    }
  } finally {
    globalThis.fetch = realFetch;
    for (const [key, value] of Object.entries(previousEnv)) {
      if (value === undefined) Deno.env.delete(key);
      else Deno.env.set(key, value);
    }
  }
});
