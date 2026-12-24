import { PalworldRuntimeService, resolveRuntimeMcpConfiguration } from './candidate/dist/runtime-mcp/runtime-service.js';

// Read-only game-thread requests using the existing UE4SS mailbox protocol.
// This entry point intentionally cannot invoke arbitrary UObject methods.
const operation = process.argv[2] ?? 'inspect_glider';
if (!['inspect_glider', 'inspect_owned_roster', 'get_world_state', 'inspect_character'].includes(operation)) {
  throw new Error('Only inspect_glider, inspect_owned_roster, get_world_state and inspect_character are accepted');
}
const service = new PalworldRuntimeService(resolveRuntimeMcpConfiguration({
  PALWORLD_RUNTIME_IPC_DIR: 'E:/SteamLibrary/steamapps/common/Palworld/Pal/Binaries/Win64/Mods/PalworldRuntimeInspector/ipc',
  PALWORLD_GAME_EXE: 'E:/SteamLibrary/steamapps/common/Palworld/Pal/Binaries/Win64/Palworld-Win64-Shipping.exe',
}));
const result = await service.execute({ operation, character_id: 'GrassBoss',
  ...(operation === 'inspect_owned_roster' ? { roster_offset: Number(process.argv[3] ?? 0), roster_limit: Number(process.argv[4] ?? 64) } : {}),
  timeout_ms: 10000 });
process.stdout.write(JSON.stringify(result) + '\n');
if (result.success !== true) process.exitCode = 1;
