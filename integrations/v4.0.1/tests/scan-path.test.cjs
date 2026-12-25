// Gather scoped-scan regression tests, run against the compiled server inside the built image:
//   docker run --rm --entrypoint node -v $PWD/tests/scan-path.test.cjs:/scan-path.test.cjs:ro IMAGE --test /scan-path.test.cjs
// v4 replaced the separate "sync files" / "sync assets" jobs with one ordered disk-vs-database diff
// (LibrarySyncFilesQueueAll). A scoped scan must restrict BOTH sides to the folder; otherwise every
// asset outside it would look missing from disk and be offlined.
const assert = require('node:assert/strict');
const { test, after } = require('node:test');
const fs = require('node:fs/promises');
const path = require('node:path');
const { createRequire } = require('node:module');
const load = createRequire('/usr/src/app/server/package.json');
load('reflect-metadata');
load('./dist/cores/storage.core.js').StorageCore.setMediaLocation('/data');
const { LibraryService } = load('./dist/services/library.service.js');
const { AssetRepository } = load('./dist/repositories/asset.repository.js');
const { ScanLibraryPathDto } = load('./dist/dtos/library.dto.js');
const { AssetStatus, JobName, JobStatus } = load('./dist/enum.js');
const { Kysely, PostgresDialect } = load('kysely');

let temporary;
after(async () => { if (temporary) await fs.rm(temporary, { recursive: true, force: true }); });

const MTIME = new Date('2026-01-01T00:00:00Z');

async function fixture() {
  temporary ||= await fs.mkdtemp('/tmp/immich-scan-path-');
  const root = path.join(temporary, 'library');
  const folder = path.join(root, 'COLM trip');
  await fs.mkdir(folder, { recursive: true });
  await fs.mkdir(root + '-other', { recursive: true });
  await fs.symlink(root + '-other', path.join(root, 'escape')).catch(error => { if (error.code !== 'EEXIST') throw error; });
  const library = { id: '11111111-1111-4111-8111-111111111111', ownerId: 'owner', importPaths: [root], exclusionPatterns: ['**/hidden/**'] };
  const queued = [], walks = [], streamed = [], offlined = [], onlined = [], updates = [];
  // Database view of the library: two assets inside the folder, one outside it.
  const assets = [
    { id: 'outside-asset', originalPath: path.join(root, 'a-other/elsewhere.jpg'), isOffline: false, status: AssetStatus.Active, fileModifiedAt: MTIME },
    { id: 'gone-asset', originalPath: path.join(folder, 'gone.jpg'), isOffline: false, status: AssetStatus.Active, fileModifiedAt: MTIME },
    { id: 'present-asset', originalPath: path.join(folder, 'present.jpg'), isOffline: false, status: AssetStatus.Active, fileModifiedAt: MTIME },
  ].sort((a, b) => (a.originalPath < b.originalPath ? -1 : 1));
  const sut = Object.create(LibraryService.prototype);
  sut.libraryRepository = {
    get: async () => library,
    update: async (id, dto) => { updates.push([id, dto]); return library; },
  };
  sut.storageRepository = {
    stat: fs.stat, realpath: fs.realpath,
    checkFileExists: async (filename, mode) => { try { await fs.access(filename, mode); return true; } catch { return false; } },
    walkOrdered: options => {
      walks.push(options);
      const files = [path.join(folder, 'new.jpg'), path.join(folder, 'present.jpg')];
      return (async function* () { yield { files, modified: files.map(() => MTIME.valueOf()) }; })();
    },
  };
  sut.assetRepository = {
    // Mirrors the repository filter: only assets below `directory/` when a directory is given.
    streamLibraryScan: (id, directory) => {
      streamed.push([id, directory]);
      const page = assets.filter(({ originalPath }) => !directory || originalPath.startsWith(directory + '/'));
      return (async function* () { if (page.length > 0) yield page; })();
    },
    setOffline: async ids => { offlined.push(...ids); },
    setOnline: async ids => { onlined.push(...ids); },
  };
  sut.jobRepository = { queue: async job => queued.push(job), queueAll: async jobs => queued.push(...jobs) };
  sut.logger = { log() {}, debug() {}, warn() {}, verbose() {} };
  return { sut, library, root, folder, queued, walks, streamed, offlined, onlined, updates };
}

test('body validation requires one path and rejects unknown fields', () => {
  assert.deepEqual(ScanLibraryPathDto.schema.parse({ path: '/photos/trip' }), { path: '/photos/trip' });
  for (const body of [{}, { path: '' }, { path: null }, { path: [] }, { path: '/photos', importPaths: ['/'] }]) {
    assert.equal(ScanLibraryPathDto.schema.safeParse(body).success, false);
  }
});

test('scoped scans queue one scan of only the requested directory; full scans remain unchanged', async () => {
  const { sut, library, folder, queued } = await fixture();
  await sut.queueScanPath(library.id, folder + '/');
  assert.deepEqual(queued, [{ name: JobName.LibrarySyncFilesQueueAll, data: { id: library.id, path: folder } }]);
  queued.length = 0;
  await sut.queueScan(library.id);
  assert.deepEqual(queued, [{ name: JobName.LibrarySyncFilesQueueAll, data: { id: library.id } }]);
});

test('outside roots, sibling prefixes, traversal, files, and symlink escapes queue no jobs', async () => {
  const { sut, library, root, folder, queued } = await fixture();
  const file = path.join(folder, 'file.jpg');
  await fs.writeFile(file, 'test');
  for (const value of ['relative', '/etc', root + '-other', folder + '/../', root + '/escape', file, root + '/missing', folder + '\0']) {
    await assert.rejects(() => sut.queueScanPath(library.id, value));
  }
  assert.deepEqual(queued, []);
});

test('scoped scan walks and diffs only the folder, never touching assets outside it', async () => {
  const { sut, library, folder, walks, streamed, queued, offlined, onlined, updates } = await fixture();
  assert.equal(await sut.handleQueueSyncFiles({ id: library.id, path: folder }), JobStatus.Success);
  assert.equal(walks.length, 1);
  assert.deepEqual(walks[0].pathsToCrawl, [folder]);
  assert.deepEqual(walks[0].exclusionPatterns, library.exclusionPatterns);
  assert.deepEqual(streamed, [[library.id, folder]]);
  assert.deepEqual(queued, [{ name: JobName.LibrarySyncFiles, data: { libraryId: library.id, paths: [path.join(folder, 'new.jpg')] } }]);
  assert.deepEqual(offlined, ['gone-asset']);
  assert.deepEqual(onlined, []);
  assert.deepEqual(updates, [], 'a scoped scan must not update the whole-library refreshedAt');
});

test('full scan still walks every import path, streams the whole library and sets refreshedAt', async () => {
  const { sut, library, root, walks, streamed, offlined, updates } = await fixture();
  assert.equal(await sut.handleQueueSyncFiles({ id: library.id }), JobStatus.Success);
  assert.deepEqual(walks[0].pathsToCrawl, [root]);
  assert.deepEqual(streamed, [[library.id, undefined]]);
  // With the (mocked) walk returning only the folder, the outside asset is offlined in a full scan.
  assert.deepEqual(offlined.sort(), ['gone-asset', 'outside-asset']);
  assert.equal(updates.length, 1);
});

test('workers revalidate the requested folder before touching the filesystem or database stream', async () => {
  const { sut, library, root, walks, streamed, offlined } = await fixture();
  await assert.rejects(() => sut.handleQueueSyncFiles({ id: library.id, path: root + '/escape' }));
  await assert.rejects(() => sut.handleQueueSyncFiles({ id: library.id, path: root + '/missing' }));
  assert.deepEqual(walks, []);
  assert.deepEqual(streamed, []);
  assert.deepEqual(offlined, []);
});

test('database scope uses a directory boundary, keeps ordering and escapes SQL LIKE wildcards', () => {
  const db = new Kysely({ dialect: new PostgresDialect({ pool: {} }) });
  const wrap = target => new Proxy(target, {
    get(object, key) {
      if (key === 'execute') return () => object.compile();
      const value = object[key];
      return typeof value === 'function' ? (...args) => wrap(value.apply(object, args)) : value;
    },
  });
  const repository = new AssetRepository({ selectFrom: table => wrap(db.selectFrom(table)) });
  const scoped = repository.getLibraryScanPage('library-id', '', '/photos/COLM_%!');
  assert.match(scoped.sql, /"originalPath" LIKE \$\d+ ESCAPE '!'/);
  assert.match(scoped.sql, /order by "originalPath"/);
  assert.ok(scoped.parameters.includes('/photos/COLM!_!%!!/%'));
  const full = repository.getLibraryScanPage('library-id', '');
  assert.doesNotMatch(full.sql, /LIKE/);
});

test('scoped discovery does not follow child symlinks into another directory', async () => {
  const { root, folder } = await fixture();
  const outside = root + '-other';
  await fs.writeFile(path.join(outside, 'outside.jpg'), 'outside');
  await fs.writeFile(path.join(folder, 'inside.jpg'), 'inside');
  await fs.symlink(outside, path.join(folder, 'linked')).catch(error => { if (error.code !== 'EEXIST') throw error; });
  const { StorageRepository } = load('./dist/repositories/storage.repository.js');
  const storage = new StorageRepository({ setContext() {}, warn() {} });
  const found = [];
  for await (const { files } of storage.walkOrdered({ pathsToCrawl: [folder], exclusionPatterns: [], includeHidden: false })) found.push(...files);
  assert.ok(found.some(filename => filename.endsWith('/inside.jpg')));
  assert.ok(found.every(filename => !filename.endsWith('/outside.jpg')));
});
