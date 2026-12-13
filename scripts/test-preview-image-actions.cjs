// Exercise the actual transfer service without a network, a gallery or a share target.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(path.join(process.env.DEVECO_SDK_HOME || 'D:/Program Files/Huawei/DevEco Studio/sdk',
  'default/openharmony/ets/build-tools/ets-loader/node_modules/typescript'));
const file = path.join(__dirname, '../entry/src/main/ets/services/PreviewImageFile.ets');
const source = ts.transpileModule(fs.readFileSync(file, 'utf8'), {
  compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
}).outputText;

const original = 'https://i0.hdslb.com/bfs/test.png?token=signed';
const bytes = Uint8Array.from([71, 73, 70, 56, 57, 97]).buffer;
const ctx = { cacheDir: '/cache' };

function fixture(config = {}) {
  const calls = [];
  const files = new Map();
  const old = 'PuraPily_image_1000_1.jpg';
  const recent = 'PuraPily_image_' + Date.now() + '_2.png';
  const kits = {
    http: {
      HttpDataType: { ARRAY_BUFFER: 1 },
      createHttp: () => ({
        async request(url, options) {
          assert.equal(url, original);
          assert.equal(options.expectDataType, 1);
          calls.push('download');
          config.onRequest?.();
          return { responseCode: config.status || 200, result: config.data ?? bytes };
        },
        destroy() { calls.push('destroy'); }
      })
    },
    image: { createImageSource: data => ({
      async getImageInfo() { assert.equal(data, bytes); return { mimeType: config.mime || 'image/gif' }; },
      async release() { calls.push('release image'); }
    }) },
    fileIo: {
      OpenMode: { WRITE_ONLY: 1, CREATE: 2, TRUNC: 4 },
      async listFile() { return [old, recent, 'other.jpg', '../' + old]; },
      async unlink(name) { files.delete(name); calls.push('unlink ' + name); },
      async open(name) { return { fd: name }; },
      async write(fd, data) {
        files.set(fd, data);
        config.onWrite?.();
        return config.short ? 1 : data.byteLength;
      },
      async close(file) { calls.push('close ' + file.fd); },
      async copyFile(name, fd) {
        assert.equal(files.get(name), bytes);
        assert.equal(fd, 'album:out');
        calls.push('copy');
      }
    },
    fileUri: { getUriFromPath: name => 'file://' + name },
    uniformTypeDescriptor: { UniformDataType: { IMAGE: 'general.image' },
      getUniformDataTypeByFilenameExtension: extension => 'general' + extension },
    photoAccessHelper: { PhotoType: { IMAGE: 1 }, getPhotoAccessHelper: () => ({
      async showAssetsCreationDialogEx(uris, settings) {
        assert.equal(settings[0].fileNameExtension, 'gif');
        assert.equal(uris[0], 'file:///cache/' + settings[0].title + '.gif');
        calls.push('dialog');
        return config.deny ? [] : ['album:out'];
      },
      async release() { calls.push('release helper'); }
    }) },
    systemShare: {
      SharedData: class { constructor(record) { Object.assign(this, record); } },
      ShareController: class {
        constructor(record) {
          assert.equal(record.content, undefined);
          assert.equal(record.utd, 'general.gif');
          assert.match(record.uri, /^file:\/\/\/cache\/PuraPily_image_\d+_\d+\.gif$/);
          assert.equal(files.get(record.uri.slice(7)), bytes);
        }
        async show() { calls.push('share'); if (config.failShare) throw Error('panel'); }
      }
    }
  };
  const scope = { exports: {}, require: () => kits, ArrayBuffer };
  vm.runInNewContext(source, scope);
  const transfer = new scope.exports.PreviewImageTransfer();
  return { calls, files, transfer, run: (action = 'save') => transfer.run(ctx, original, action) };
}

(async () => {
  const saved = fixture();
  assert.equal(await saved.run(), true);
  assert.equal(saved.files.size, 0);
  assert.deepEqual(saved.calls.filter(c => !c.includes('/cache/')),
    ['download', 'destroy', 'release image', 'dialog', 'copy', 'close album:out', 'release helper']);
  const denied = fixture({ deny: true });
  assert.equal(await denied.run(), false);
  assert.equal(denied.files.size, 0);
  assert.ok(!denied.calls.includes('copy') && denied.calls.includes('release helper'));
  const shared = fixture();
  assert.equal(await shared.run('share'), true);
  assert.equal(shared.files.size, 1); // receiver may open the URI after the controller returns
  assert.deepEqual(shared.calls.filter(c => c.startsWith('unlink')), ['unlink /cache/PuraPily_image_1000_1.jpg']);
  for (const event of ['onRequest', 'onWrite']) {
    const task = fixture({ [event]: () => task.transfer.cancel() });
    assert.equal(await task.run(), false);
    assert.equal(task.files.size, 0);
    assert.equal(task.calls.filter(c => c === 'destroy').length, 1);
    assert.ok(!task.calls.includes('dialog'));
  }
  for (const config of [{ status: 403 }, { data: new ArrayBuffer(0) }, { mime: 'text/html' },
    { short: true }, { failShare: true }]) {
    const task = fixture(config);
    await assert.rejects(task.run('share'));
    assert.equal(task.files.size, 0);
    assert.equal(task.calls.filter(c => c === 'destroy').length, 1);
    assert.equal(task.calls.includes('share'), !!config.failShare);
  }
  console.log('PASS: original image bytes, album approval/denial, native file share, cancellation and cleanup');
})().catch(err => { console.error(err); process.exitCode = 1; });
