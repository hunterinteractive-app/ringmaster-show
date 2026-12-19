// Run with: node --test supabase/functions/sweepstakes-download-reports/handler.test.cjs
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {mkdtempSync,rmSync}=require('node:fs');
const {tmpdir}=require('node:os');
const {join,resolve}=require('node:path');
const {execFileSync}=require('node:child_process');
const output=mkdtempSync(join(tmpdir(),'portal-download-'));
execFileSync(process.execPath,[resolve('node_modules/typescript/bin/tsc'),join(__dirname,'handler.ts'),'--target','es2022','--module','commonjs','--outDir',output,'--skipLibCheck']);
process.on('exit',()=>rmSync(output,{recursive:true,force:true}));
const {createReportDownloadHandler}=require(join(output,'handler.js'));
function setup({
  visible = true, status = 'generated', readyArba = false, triggerFails = false,
  queueFails = false, alreadyPending = false, variants = false, stateClub = false,
} = {}) {
  let triggers = 0;
  const requestedArtifacts = [];
  const signatures = [];
  const clubName = readyArba ? 'ARBA' : 'Club';
  const mainRow = {
    portal_club_id: 'club', show_id: 'show', sanction_number: '123', club_name: clubName,
    section_label: 'Open A', breed_name: stateClub ? null : 'Czech Frosty',
    sanctioning_body: stateClub ? 'STATE CLUB' : 'NATIONAL CLUB', report_artifact_id: 'report',
  };
  const mainArtifact = {
    id: 'report', finalize_run_id: 'run', scope_key: 'scope', section_ids: ['a'],
    report_name: readyArba ? 'arba_report' : stateClub ? 'details_by_breed' : 'sweepstakes_report',
    artifact_status: status, storage_bucket: 'reports', storage_path: 'file.pdf',
    metadata: { club_name: clubName, sanction_number: '123', breed_name: stateClub ? 'All Breeds' : 'Czech Frosty' },
  };
  const sections = [
    { id: 'a', kind: 'open', letter: 'A', display_name: null },
    { id: 'b', kind: 'open', letter: 'B', display_name: 'Second Open Show' },
  ];
  const rows = [mainRow];
  const artifacts = [mainArtifact];
  if (variants) {
    rows.push({ ...mainRow, section_label: 'Second Open Show', report_artifact_id: 'report-b' });
    rows.push({ ...mainRow, breed_name: 'Dutch', report_artifact_id: 'report-dutch' });
    artifacts.push({
      ...mainArtifact, id: 'report-b',
      section_ids: ['a', 'b'], metadata: { ...mainArtifact.metadata, section_id: 'b' },
    });
    artifacts.push({
      ...mainArtifact, id: 'report-dutch',
      metadata: { ...mainArtifact.metadata, breed_name: 'Dutch' },
    });
  }
  const user = {
    auth: { getUser: async () => ({ data: { user: { id: 'chair' } } }) },
    rpc: async () => ({ data: visible ? rows : [] }),
  };
  const tables = { show_report_artifacts: artifacts, show_sections: sections };
  const admin = {
    from(table) {
      const chain = {
        select: () => chain, eq: () => chain, in: () => chain, order: () => chain,
        then: (resolve) => Promise.resolve({ data: tables[table] ?? [] }).then(resolve),
      };
      return chain;
    },
    async rpc(name, params) {
      assert.equal(name, 'request_portal_report_regeneration');
      requestedArtifacts.push(params.p_artifact_id);
      return queueFails
        ? { error: { message: 'queue error' } }
        : { data: { queued_count: alreadyPending ? 0 : 1, already_pending: alreadyPending } };
    },
    storage: { from: () => ({
      async createSignedUrl(path, ttl) {
        signatures.push(ttl);
        return { data: { signedUrl: 'https://example.test/report' } };
      },
    }) },
  };
  const handler = createReportDownloadHandler({
    createClient: (_, key) => key === 'anon' ? user : admin,
    supabaseUrl: 'url', anonKey: 'anon', serviceRole: 'service',
    async triggerWorker() {
      assert.ok(requestedArtifacts.length > 0);
      triggers++;
      if (triggerFails) throw new Error('provider secret must not leak');
    },
  });
  return {
    run: (refresh, scope = {}) => handler(new Request('https://api.test', {
      method: 'POST', headers: { Authorization: 'Bearer test', 'Content-Type': 'application/json' },
      body: JSON.stringify({ show_id: 'show', portal_club_id: 'club', sanction_number: '123', refresh, ...scope }),
    })),
    queues: () => requestedArtifacts.length,
    triggers: () => triggers,
    requestedArtifacts,
    signatures,
  };
}

test('Reused sanction numbers stay scoped to the selected section and breed', async () => {
  const fixture = setup({ variants: true });
  const selection = { section_label: 'Second Open Show', breed_name: 'Czech Frosty' };
  assert.equal((await fixture.run(true, selection)).status, 202);
  assert.deepEqual(fixture.requestedArtifacts, ['report-b']);
  const download = await fixture.run(false, { section_label: 'Open A', breed_name: 'Czech Frosty' });
  assert.equal(download.status, 200);
  assert.equal((await download.json()).downloads.length, 1);
  assert.deepEqual(fixture.signatures, [900, 900]);
});

test('An ambiguous legacy selection cannot queue or sign another section', async () => {
  const fixture = setup({ variants: true });
  assert.equal((await fixture.run(true)).status, 409);
  assert.equal(fixture.queues(), 0);
  assert.equal(fixture.signatures.length, 0);
});

test('An unavailable breed or section cannot queue or sign a report', async () => {
  const fixture = setup({ variants: true });
  assert.equal((await fixture.run(true, { section_label: 'Second Open Show', breed_name: 'Dutch' })).status, 403);
  assert.equal(fixture.queues(), 0);
  assert.equal(fixture.signatures.length, 0);
});

test('An all-breed state club report remains available in its section', async () => {
  const fixture = setup({ stateClub: true });
  assert.equal((await fixture.run(false, { section_label: 'Open A', breed_name: null })).status, 200);
  assert.deepEqual(fixture.signatures, [900, 900]);
});
test('Download requests fresh regeneration even when reports already exist',async()=>{const f=setup();assert.equal((await f.run(true)).status,202);assert.equal(f.queues(),1);assert.equal(f.signatures.length,0)});
test('Polling retrieves completed files without restarting regeneration',async()=>{const f=setup();const r=await f.run(false);assert.equal(r.status,200);assert.equal((await r.json()).downloads.length,1);assert.equal(f.queues(),0);assert.deepEqual(f.signatures,[900,900])});
test('Failed reports can be explicitly retried',async()=>{const f=setup({status:'failed'});assert.equal((await f.run(true)).status,202);assert.equal(f.queues(),1)});
test('Polling queued jobs remains pending and does not requeue',async()=>{const f=setup({status:'queued'});assert.equal((await f.run(false)).status,202);assert.equal(f.queues(),0)});
test('Unassigned chair cannot queue or download reports',async()=>{const f=setup({visible:false});assert.equal((await f.run(true)).status,403);assert.equal(f.queues(),0);assert.equal(f.signatures.length,0)});
test('ARBA warnings with files are downloadable after regeneration',async()=>{const f=setup({status:'warning',readyArba:true});assert.equal((await f.run(false)).status,200)});
test('Download wakes worker after queue commits',async()=>{const f=setup();const r=await f.run(true);assert.equal((await r.json()).worker_trigger,'requested');assert.equal(f.triggers(),1)});
test('Pending generation can wake worker without resetting queued work',async()=>{const f=setup({alreadyPending:true});assert.equal((await f.run(true)).status,202);assert.equal(f.triggers(),1)});
test('Trigger failure keeps queued report available to scheduled backup',async()=>{const f=setup({triggerFails:true});const r=await f.run(true);assert.equal(r.status,202);const body=await r.json();assert.equal(body.worker_trigger,'scheduled_backup');assert.equal(JSON.stringify(body).includes('secret'),false);assert.equal(f.queues(),1)});
test('Polling never triggers worker',async()=>{for(const status of ['queued','generated']){const f=setup({status});await f.run(false);assert.equal(f.triggers(),0)}});
test('Unauthorized requests never trigger worker',async()=>{const f=setup({visible:false});await f.run(true);assert.equal(f.triggers(),0)});
test('Failed queue request never triggers worker',async()=>{const f=setup({queueFails:true});assert.equal((await f.run(true)).status,500);assert.equal(f.triggers(),0)});
