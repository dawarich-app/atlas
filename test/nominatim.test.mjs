import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { test } from 'node:test';

const read = file => readFileSync(new URL('../' + file, import.meta.url), 'utf8');

test('managed Nominatim is private and opt-in in the two full stacks', () => {
  for (const file of ['compose.yml', 'compose.dev.yml']) {
    const compose = read(file);
    assert.match(compose, /ATLAS_MANAGE_NOMINATIM: "true"/);
    const service = compose.split('\n  nominatim:\n')[1].split(/\n  \w/)[0];
    assert.match(service, /profiles: \[nominatim\]/);
    assert.match(service, /PBF_PATH: \/osm\/nominatim.osm.pbf/);
    assert.match(service, /\.\/data\/osm:\/osm:ro/);
    assert.match(service, /source: nominatim-db/);
    assert.match(service, /target: \/var\/lib\/postgresql\/16\n/);
    assert.match(service, /nocopy: true/);
    assert.doesNotMatch(service, /ports:/);
  }

  assert.doesNotMatch(read('compose.dokploy.yml'), /ATLAS_MANAGE_NOMINATIM|^  nominatim:/m);
});

test('only changed input invalidates a completed, Atlas-managed import', t => {
  const root = mkdtempSync(join(tmpdir(), 'atlas-nominatim-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const input = join(root, 'region.osm.pbf');
  const complete = join(root, 'main/import-finished');
  const run = () => execFileSync('bash', ['-c', script], {
    env: { ...process.env, PBF_PATH: input, ROOT: root }, stdio: 'pipe'
  });
  const script = read('scripts/nominatim/start.sh')
    .replaceAll('/var/lib/postgresql/16', '$ROOT')
    .replace('sed -i ', "sed -i.bak ")
    .replace('/etc/postgresql/16/main/postgresql.conf', '$ROOT/postgresql.conf')
    .replace('/app/atlas-bash-env', '$ROOT/atlas-bash-env')
    .replace('exec /app/start.sh', 'echo started');
  assert.throws(run, /select at least one region/);
  writeFileSync(join(root, 'postgresql.conf'), "listen_addresses='*'\n");
  writeFileSync(input, 'Berlin');
  assert.match(run().toString(), /started/);
  assert.equal(readFileSync(join(root, 'postgresql.conf'), 'utf8').trim(), "listen_addresses = ''");
  writeFileSync(join(root, 'main/PG_VERSION'), '16');
  writeFileSync(complete, '');
  writeFileSync(input, 'Berlin');
  run();
  assert.ok(existsSync(complete));
  writeFileSync(input, 'Munich');
  run();
  assert.ok(!existsSync(complete));
  run();
  assert.ok(!existsSync(complete), 'only the upstream importer may mark completion');
  writeFileSync(complete, '');
  rmSync(join(root, 'atlas-input'));
  assert.throws(run, /unmanaged database/);
  assert.ok(existsSync(complete));
});
