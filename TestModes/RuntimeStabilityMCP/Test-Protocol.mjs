import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { readFile, writeFile, mkdir, copyFile } from 'node:fs/promises';
import { readFileSync } from 'node:fs';
import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const root = path.dirname(fileURLToPath(import.meta.url));
const upstream = 'C:/Users/wjdck/Documents/UnrealPalworldMCP/Unreal_mcp';
const requireUpstream = createRequire(path.join(upstream, 'package.json'));
const ts = requireUpstream('typescript');
const changedNames = ['palworld-window-controller', 'runtime-service', 'server'];
const compilerOptions = {
  target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.NodeNext,
  moduleResolution: ts.ModuleResolutionKind.NodeNext, strict: true,
  noEmit: true, noUnusedLocals: true, noUnusedParameters: true,
  noImplicitReturns: true, skipLibCheck: true, types: ['node'],
  typeRoots: [path.join(upstream, 'node_modules/@types')],
};
const host = ts.createCompilerHost(compilerOptions);
const originalReadFile = host.readFile.bind(host);
const replacedPaths = new Map(changedNames.map(name => [
  path.resolve(upstream, `src/runtime-mcp/${name}.ts`).toLowerCase(),
  path.resolve(root, `candidate/src/runtime-mcp/${name}.ts`),
]));
host.readFile = filename => {
  const replacement = replacedPaths.get(path.resolve(filename).toLowerCase());
  return replacement ? readFileSync(replacement, 'utf8') : originalReadFile(filename);
};
const program = ts.createProgram(changedNames.map(name => path.join(upstream, `src/runtime-mcp/${name}.ts`)), compilerOptions, host);
const diagnostics = ts.getPreEmitDiagnostics(program);
assert.equal(diagnostics.length, 0, ts.formatDiagnosticsWithColorAndContext(diagnostics, {
  getCanonicalFileName: f => f, getCurrentDirectory: () => upstream, getNewLine: () => '\n',
}));
const dist = path.join(root, 'candidate/dist/runtime-mcp');
await mkdir(dist, { recursive: true });
await writeFile(path.join(root, 'candidate/package.json'), '{"type":"module","private":true}\n');
for (const name of ['line-protocol', 'file-runtime-client', 'event-store']) {
  await copyFile(path.join(upstream, `dist/runtime-mcp/${name}.js`), path.join(dist, `${name}.js`));
}
for (const name of ['palworld-window-controller', 'runtime-service', 'server']) {
  const text = await readFile(path.join(root, `candidate/src/runtime-mcp/${name}.ts`), 'utf8');
  const result = ts.transpileModule(text, {
    compilerOptions: { target: ts.ScriptTarget.ES2022, module: ts.ModuleKind.ES2022, strict: true },
    reportDiagnostics: true,
    fileName: `${name}.ts`,
  });
  assert.equal((result.diagnostics ?? []).filter(d => d.category === ts.DiagnosticCategory.Error).length, 0);
  await writeFile(path.join(dist, `${name}.js`), result.outputText);
}
const { PalworldRuntimeService } = await import(pathToFileURL(path.join(dist, 'runtime-service.js')));
const calls = [];
const fake = {
  pressKey: async (...args) => { calls.push(['key', ...args]); return { success: true, operation: 'press_key' }; },
  pressKeys: async (...args) => { calls.push(['keys', ...args]); return { success: true, operation: 'press_keys' }; },
  holdMouse: async (...args) => { calls.push(['mouse', ...args]); return { success: true, operation: 'hold_mouse' }; },
};
const service = new PalworldRuntimeService({ configured: true, gameExecutable: 'E:/Test/Palworld-Win64-Shipping.exe', ipcDirectory: path.join(root,'unused-ipc'), source: 'fallback' }, fake);
for (const key of ['Q','C','LEFTSHIFT','LEFTCONTROL']) assert.equal((await service.execute({operation:'press_game_key',key})).success, true);
assert.equal((await service.execute({operation:'press_game_keys',keys:['LEFTSHIFT','W'],key_hold_ms:160})).success, true);
assert.equal((await service.execute({operation:'hold_game_mouse',mouse_buttons:['RIGHT','LEFT'],mouse_hold_ms:300})).success, true);
assert.deepEqual(calls.at(-2), ['keys', ['LEFTSHIFT','W'],160]);
assert.deepEqual(calls.at(-1), ['mouse', ['RIGHT','LEFT'],300,0.5,0.5]);
const goodCount = calls.length;
for (const request of [
  {operation:'press_game_keys',keys:['ALT']},
  {operation:'press_game_keys',keys:['W','W']},
  {operation:'press_game_keys',keys:[]},
  {operation:'press_game_keys',keys:['W','A','S','D']},
  {operation:'press_game_keys',keys:['W'],key_hold_ms:2001},
  {operation:'press_game_keys',keys:['W'],key_hold_ms:3.5},
  {operation:'hold_game_mouse',mouse_buttons:['MIDDLE']},
  {operation:'hold_game_mouse',mouse_buttons:['LEFT','LEFT']},
  {operation:'hold_game_mouse',mouse_buttons:['LEFT'],mouse_hold_ms:-1},
  {operation:'hold_game_mouse',mouse_buttons:['LEFT'],x_normalized:NaN},
  {operation:'hold_game_mouse',mouse_buttons:['LEFT'],y_normalized:1.1},
  {operation:'call_method',method:'SetLocation'},
  {operation:'inspect_owned_roster',roster_offset:-1},
  {operation:'inspect_owned_roster',roster_offset:4097},
  {operation:'inspect_owned_roster',roster_limit:65},
  {operation:'inspect_owned_roster',roster_limit:1.5},
]) assert.equal((await service.execute(request)).success, false, JSON.stringify(request));
assert.equal(calls.length,goodCount);
const runtimeRequests = [];
service.requestRuntime = async (request, timeout) => { runtimeRequests.push([request, timeout]); return {success:true,operation:request.operation}; };
assert.equal((await service.execute({operation:'inspect_owned_roster',roster_offset:64,roster_limit:16})).success,true);
assert.deepEqual(runtimeRequests,[[{operation:'inspect_owned_roster',roster_offset:64,roster_limit:16},5000]]);
console.log('INPUT_PROTOCOL PASS strict_typecheck=true transpile=true key_extensions=4 bounded_combo=true bounded_mouse=true owned_roster_protocol=true invalid_no_dispatch=16 arbitrary_ufunction_rejected=true no_live_input=true');
