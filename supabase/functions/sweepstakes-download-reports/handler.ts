// @ts-nocheck
const corsHeaders = {
  "Access-Control-Allow-Origin": "https://sweepstakes.ringmasterone.com",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const json = (body: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
const normalized = (value: unknown) => String(value ?? "").trim().toLowerCase();
const sectionName = (section: { kind: string; letter: string; display_name?: string | null }) =>
  section.display_name ||
  `${section.kind.charAt(0).toUpperCase()}${section.kind.slice(1)} ${section.letter.toUpperCase()}`;

export function createReportDownloadHandler({ createClient, supabaseUrl, anonKey, serviceRole, triggerWorker }: any) {
return async (request: Request) => {
  if (request.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);
  const origin = request.headers.get("origin");
  if (origin && origin !== "https://sweepstakes.ringmasterone.com" && !origin.startsWith("http://localhost:")) return json({ error: "Not allowed" }, 403);

  const authHeader = request.headers.get("Authorization") ?? "";
  if (!supabaseUrl || !anonKey || !serviceRole || !authHeader) return json({ error: "Unauthorized" }, 401);

  const userClient = createClient(supabaseUrl, anonKey, { global: { headers: { Authorization: authHeader } } });
  const admin = createClient(supabaseUrl, serviceRole, { auth: { autoRefreshToken: false, persistSession: false } });
  const { data: { user }, error: userError } = await userClient.auth.getUser();
  if (userError || !user) return json({ error: "Unauthorized" }, 401);

  const body = await request.json().catch(() => ({}));
  if (!body || typeof body !== "object") return json({ error: "Report details are missing." }, 400);
  const showId = String(body.show_id ?? "").trim();
  const portalClubId = String(body.portal_club_id ?? "").trim();
  const sanctionNumber = String(body.sanction_number ?? "").trim();
  const refreshRequested = body.refresh === true;
  if (!showId || !portalClubId) return json({ error: "Report details are missing." }, 400);

  // This RPC is the authorization boundary: it only returns rows assigned to
  // the signed-in chair (or the designated tester preview account).
  const { data: visibleRows, error: visibleError } = await userClient.rpc("get_sweepstakes_portal_shows_payload");
  if (visibleError) return json({ error: "We could not confirm portal access." }, 403);
  const matchingRows = (visibleRows ?? []).filter((row: any) =>
    String(row.portal_club_id) === portalClubId &&
    String(row.show_id) === showId &&
    String(row.sanction_number ?? "").trim() === sanctionNumber &&
    (!Object.hasOwn(body, "section_label") || normalized(row.section_label) === normalized(body.section_label)) &&
    (!Object.hasOwn(body, "breed_name") || normalized(row.breed_name) === normalized(body.breed_name))
  );
  if (!matchingRows.length) return json({ error: "That report is not available to this portal account." }, 403);
  if (matchingRows.length !== 1) return json({ error: "Please reload the portal and select a specific show section." }, 409);

  const [visible] = matchingRows;
  const clubName = String(visible.club_name ?? "");
  const bodyName = String(visible.sanctioning_body ?? "").trim().toUpperCase();
  const sectionLabel = normalized(visible.section_label);
  const isArba = normalized(clubName) === "arba";
  let sectionId: string | null = null;
  if (sectionLabel && !isArba) {
    const { data: sections, error: sectionError } = await admin
      .from("show_sections")
      .select("id, display_name, kind, letter")
      .eq("show_id", showId);
    if (sectionError) return json({ error: "We could not locate the show section." }, 500);
    const matchingSections = (sections ?? []).filter((section) => normalized(sectionName(section)) === sectionLabel);
    if (matchingSections.length !== 1) return json({ error: "The report's show section could not be identified." }, 409);
    sectionId = matchingSections[0].id;
  }

  const { data: artifacts, error: artifactError } = await admin
    .from("show_report_artifacts")
    .select("id, finalize_run_id, scope_key, section_ids, report_name, artifact_status, storage_bucket, storage_path, file_name, metadata, generated_at")
    .eq("show_id", showId)
    .eq("is_current", true);
  if (artifactError) return json({ error: "We could not locate the report files." }, 500);

  const matching = (artifacts ?? []).filter((artifact: any) => {
    const meta = artifact.metadata ?? {};
    if (isArba) return artifact.report_name === "arba_report" && String(artifact.id) === String(visible.report_artifact_id);
    if (normalized(meta.club_name) !== normalized(clubName)) return false;

    // Older artifacts can lack a label, but the report still has a section ID.
    const artifactSectionId = String(meta.section_id ?? "").trim() ||
      (artifact.section_ids?.length === 1 ? artifact.section_ids[0] : "");
    if (sectionId && (artifactSectionId ? artifactSectionId !== sectionId : normalized(meta.section_label) !== sectionLabel)) return false;

    if (bodyName === "STATE CLUB") {
      if (!["details_by_breed", "exh_by_breed", "best_display_report"].includes(artifact.report_name)) return false;
      return String(meta.sanction_number ?? sanctionNumber).trim() === sanctionNumber;
    }
    if (!["sweepstakes_report", "breed_results_detail_report", "details_by_breed", "exh_by_breed"].includes(artifact.report_name)) return false;
    return String(meta.sanction_number ?? "").trim() === sanctionNumber &&
      normalized(meta.breed_name) === normalized(visible.breed_name);
  }).sort((a: any, b: any) => String(a.report_name).localeCompare(String(b.report_name)));

  if (!matching.length) return json({ error: "The report files are still being prepared." }, 409);
  const isReady = (artifact: any) =>
    artifact.artifact_status === "generated" ||
    (isArba && artifact.artifact_status === "warning");

  // The portal only exposes an aggregate of its own authorized report jobs.
  // Queue timestamps let the chair see whether the renderer is actively working
  // instead of being left with an indeterminate "Preparing" state.
  const getProgress = async (currentArtifacts: any[]) => {
    const artifactIds = currentArtifacts.map((artifact: any) => artifact.id);
    const { data: tasks, error: taskError } = await admin
      .from("show_task_queue")
      .select("report_artifact_id, task_status, created_at, started_at, heartbeat_at, available_at")
      .eq("task_type", "render_report")
      .in("report_artifact_id", artifactIds)
      .order("created_at", { ascending: false });
    if (taskError) {
      console.error("Could not load Sweepstakes report progress", taskError);
    }

    const latestTaskByArtifact = new Map<string, any>();
    for (const task of tasks ?? []) {
      const artifactId = String(task.report_artifact_id ?? "");
      if (artifactId && !latestTaskByArtifact.has(artifactId)) {
        latestTaskByArtifact.set(artifactId, task);
      }
    }
    const now = Date.now();
    const pending = currentArtifacts.filter((artifact: any) => {
      const taskStatus = String(
        latestTaskByArtifact.get(String(artifact.id))?.task_status ?? "",
      );
      return !isReady(artifact) || ["queued", "running"].includes(taskStatus);
    });
    const stalled = pending.some((artifact: any) => {
      const task = latestTaskByArtifact.get(String(artifact.id));
      if (!task) return false;
      const taskStatus = String(task.task_status ?? "");
      const lastActivity = task.heartbeat_at ?? task.started_at ?? task.available_at ?? task.created_at;
      const age = lastActivity ? now - new Date(lastActivity).getTime() : 0;
      return (taskStatus === "running" && age > 75_000) ||
        (taskStatus === "queued" && age > 300_000);
    });
    const hasRunningTask = pending.some((artifact: any) =>
      String(latestTaskByArtifact.get(String(artifact.id))?.task_status ?? "") === "running",
    );
    return {
      completed: currentArtifacts.length - pending.length,
      total: currentArtifacts.length,
      phase: stalled ? "stalled" : hasRunningTask ? "rendering" : "queued",
      // Queue delays vary; do not promise a render-time estimate for queued work.
      estimated_seconds_remaining: stalled || !hasRunningTask ? null : Math.max(15, pending.length * 25),
    };
  };

  // A chair's explicit refresh request (Download) requests a new report,
  // not merely a cache check. Re-render every artifact in this authorized
  // section so the files always reflect the current show data and scoring.
  // Polling requests set refresh=false, so they observe that single render job
  // rather than queue it again.
  if (refreshRequested) {
    const refreshes = await Promise.all(matching.map((artifact: any) =>
        admin.rpc("request_portal_report_regeneration", {
          p_show_id: showId,
          p_finalize_run_id: artifact.finalize_run_id,
          p_scope_key: artifact.scope_key,
          p_artifact_id: artifact.id,
        }),
      ),
    );
    const refreshError = refreshes.find((result: any) => result.error)?.error;
    if (refreshError) {
      console.error("Could not queue a fresh Sweepstakes report", refreshError);
      return json({ error: "We could not queue the latest report files." }, 500);
    }
    let workerTrigger = "requested";
    try {
      // Queue commits first; an authorized Download then wakes the worker.
      // Polling never invokes the scheduler or resets the report generation.
      await triggerWorker();
    } catch {
      // Do not expose provider errors (which can contain credential details).
      console.warn("Immediate report worker dispatch failed; scheduled backup will process the queue.");
      workerTrigger = "scheduled_backup";
    }
    return json({ refreshing: true, worker_trigger: workerTrigger, retry_after_ms: 2000, progress: await getProgress(matching) }, 202);
  }

  if (!matching.every(isReady)) {
    const hasFailure = matching.some((artifact: any) => artifact.artifact_status === "failed");
    return json(
      hasFailure
        ? { error: "The latest report could not be prepared. Please try again shortly." }
        : { refreshing: true, retry_after_ms: 2000, progress: await getProgress(matching) },
      hasFailure ? 500 : 202,
    );
  }

  if (matching.some((artifact: any) => !artifact.storage_bucket || !artifact.storage_path)) {
    return json({ error: "The refreshed report files are still being saved." }, 409);
  }
  const downloads = [];
  for (const artifact of matching) {
    const name = artifact.file_name || `${artifact.report_name}.pdf`;
    const [{ data: download, error: downloadError }, { data: view, error: viewError }] = await Promise.all([
      admin.storage.from(artifact.storage_bucket).createSignedUrl(artifact.storage_path, 900, { download: name }),
      admin.storage.from(artifact.storage_bucket).createSignedUrl(artifact.storage_path, 900),
    ]);
    if (downloadError || viewError || !download?.signedUrl || !view?.signedUrl) return json({ error: "We could not prepare the report files." }, 500);
    downloads.push({ name, url: download.signedUrl, view_url: view.signedUrl });
  }
  return json({ downloads });
};
}
