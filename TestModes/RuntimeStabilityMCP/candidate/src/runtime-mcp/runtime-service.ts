import path from 'node:path';
import { randomUUID } from 'node:crypto';
import { existsSync } from 'node:fs';

import {
  FileRuntimeClient,
  RuntimeTransportError,
} from './file-runtime-client.js';
import {
  RUNTIME_EVENT_TYPES,
  RuntimeEventStore,
  type RuntimeEventType,
} from './event-store.js';
import { nestProtocolRecord, type ProtocolRecord } from './line-protocol.js';
import {
  PALWORLD_GAME_KEYS,
  PowerShellPalworldWindowController,
  type PalworldGameKey,
  type PalworldWindowController,
  type PalworldWindowResult,
} from './palworld-window-controller.js';

const CALL_METHODS = [
  'OnStartOwnerAction',
  'ReloadWeapon',
  'AttackForEnemy',
] as const;

type CallMethod = typeof CALL_METHODS[number];

export type RuntimeMcpConfiguration = {
  configured: boolean;
  gameExecutable: string;
  ipcDirectory: string;
  source:
    | 'PALWORLD_RUNTIME_IPC_DIR'
    | 'PALWORLD_UE4SS_ROOT'
    | 'PALWORLD_UE4SS_ROOT_GAME_CWD'
    | 'fallback';
};

function gameExecutableForIpc(
  ipcDirectory: string,
  environment: NodeJS.ProcessEnv,
): string {
  const explicitExecutable = environment.PALWORLD_GAME_EXE?.trim();
  if (explicitExecutable) return path.resolve(explicitExecutable);
  return path.resolve(
    ipcDirectory,
    '..',
    '..',
    '..',
    'Palworld-Win64-Shipping.exe',
  );
}

function findGameWorkingDirectoryIpc(ue4ssRoot: string): string | undefined {
  let cursor = path.resolve(ue4ssRoot);
  for (let depth = 0; depth <= 6; depth += 1) {
    const gameWorkingDirectory = path.join(cursor, 'Pal', 'Binaries', 'Win64');
    if (existsSync(gameWorkingDirectory)) {
      return path.join(
        gameWorkingDirectory,
        'Mods',
        'PalworldRuntimeInspector',
        'ipc',
      );
    }
    const parent = path.dirname(cursor);
    if (parent === cursor) break;
    cursor = parent;
  }
  return undefined;
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function stringArgument(
  args: Record<string, unknown>,
  key: string,
  fallback?: string,
): string | undefined {
  const value = args[key];
  if (value === undefined) return fallback;
  return typeof value === 'string' ? value.trim() : undefined;
}

function integerArgument(
  args: Record<string, unknown>,
  key: string,
  fallback: number,
  minimum: number,
  maximum: number,
): number {
  const value = args[key];
  if (value === undefined) return fallback;
  if (typeof value !== 'number' || !Number.isInteger(value)) return Number.NaN;
  return Math.min(maximum, Math.max(minimum, value));
}

function numberArgument(
  args: Record<string, unknown>,
  key: string,
  fallback: number,
): number {
  const value = args[key];
  if (value === undefined) return fallback;
  return typeof value === 'number' && Number.isFinite(value)
    ? value
    : Number.NaN;
}

function booleanArgument(
  args: Record<string, unknown>,
  key: string,
  fallback: boolean,
): boolean | undefined {
  const value = args[key];
  if (value === undefined) return fallback;
  return typeof value === 'boolean' ? value : undefined;
}

function errorResult(operation: string, code: string, message: string, details?: unknown) {
  return {
    success: false,
    operation,
    requestAccepted: false,
    warnings: [],
    errors: [{ code, message, ...(details === undefined ? {} : { details }) }],
  };
}

function delay(milliseconds: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

export function resolveRuntimeMcpConfiguration(
  environment: NodeJS.ProcessEnv = process.env,
): RuntimeMcpConfiguration {
  const explicitIpc = environment.PALWORLD_RUNTIME_IPC_DIR?.trim();
  if (explicitIpc) {
    const ipcDirectory = path.resolve(explicitIpc);
    return {
      configured: true,
      gameExecutable: gameExecutableForIpc(ipcDirectory, environment),
      ipcDirectory,
      source: 'PALWORLD_RUNTIME_IPC_DIR',
    };
  }

  const ue4ssRoot = environment.PALWORLD_UE4SS_ROOT?.trim();
  if (ue4ssRoot) {
    const gameWorkingDirectoryIpc = findGameWorkingDirectoryIpc(ue4ssRoot);
    if (gameWorkingDirectoryIpc) {
      return {
        configured: true,
        gameExecutable: gameExecutableForIpc(
          gameWorkingDirectoryIpc,
          environment,
        ),
        ipcDirectory: gameWorkingDirectoryIpc,
        source: 'PALWORLD_UE4SS_ROOT_GAME_CWD',
      };
    }
    const ipcDirectory = path.join(
      path.resolve(ue4ssRoot),
      'Mods',
      'PalworldRuntimeInspector',
      'ipc',
    );
    return {
      configured: true,
      gameExecutable: gameExecutableForIpc(ipcDirectory, environment),
      ipcDirectory,
      source: 'PALWORLD_UE4SS_ROOT',
    };
  }

  const ipcDirectory = path.resolve(
    process.cwd(),
    'ue4ss',
    'PalworldRuntimeInspector',
    'ipc',
  );
  return {
    configured: false,
    gameExecutable: gameExecutableForIpc(ipcDirectory, environment),
    ipcDirectory,
    source: 'fallback',
  };
}

export class PalworldRuntimeService {
  readonly configuration: RuntimeMcpConfiguration;
  private readonly client: FileRuntimeClient;
  private readonly events: RuntimeEventStore;
  private readonly windowController: PalworldWindowController;

  constructor(
    configuration = resolveRuntimeMcpConfiguration(),
    windowController?: PalworldWindowController,
  ) {
    this.configuration = configuration;
    this.client = new FileRuntimeClient({ ipcDirectory: configuration.ipcDirectory });
    this.events = new RuntimeEventStore(this.client.eventsDirectory);
    this.windowController = windowController
      ?? new PowerShellPalworldWindowController({
        gameExecutable: configuration.gameExecutable,
      });
  }

  async execute(rawArguments: unknown): Promise<Record<string, unknown>> {
    if (!isRecord(rawArguments)) {
      return errorResult('unknown', 'invalid_arguments', 'Tool arguments must be an object');
    }
    const operation = stringArgument(rawArguments, 'operation');
    if (!operation) {
      return errorResult('unknown', 'operation_required', 'operation is required');
    }

    switch (operation) {
      case 'get_capabilities':
        return this.getCapabilities();
      case 'get_status':
        return this.getStatus();
      case 'launch_game':
        return this.launchGame(rawArguments);
      case 'get_game_window':
        return this.getGameWindow();
      case 'wait_for_game_window':
        return this.waitForGameWindow(rawArguments);
      case 'capture_game_window':
        return this.captureGameWindow(rawArguments);
      case 'focus_game_window':
        return this.focusGameWindow();
      case 'press_game_key':
        return this.pressGameKey(rawArguments);
      case 'press_game_keys':
        return this.pressGameKeys(rawArguments);
      case 'hold_game_mouse':
        return this.holdGameMouse(rawArguments);
      case 'click_game_window':
        return this.clickGameWindow(rawArguments);
      case 'get_world_state':
        return this.getWorldState(rawArguments);
      case 'wait_for_world_ready':
        return this.waitForWorldReady(rawArguments);
      case 'inspect_actor':
        return this.inspectActor(rawArguments);
      case 'inspect_character':
        return this.inspectCharacter(rawArguments);
      case 'inspect_glider':
        return this.inspectGlider(rawArguments);
      case 'inspect_owned_roster':
        return this.inspectOwnedRoster(rawArguments);
      case 'call_method':
        return this.callMethod(rawArguments);
      case 'subscribe_events':
        return this.subscribeEvents(rawArguments);
      case 'poll_events':
        return this.pollEvents(rawArguments);
      case 'unsubscribe_events':
        return this.unsubscribeEvents(rawArguments);
      default:
        return errorResult(operation, 'unknown_operation', `Unsupported operation: ${operation}`);
    }
  }

  private async getCapabilities(): Promise<Record<string, unknown>> {
    const status = await this.getStatusSnapshot();
    return {
      success: true,
      operation: 'get_capabilities',
      runtimeAvailable: status.online,
      capabilities: {
        inspection: {
          worldReady: true,
          actorByClass: true,
          actorLocation: true,
          actorTickEnabled: true,
          scalarProperties: true,
          currentAction: true,
          topParentAction: true,
          shooterWeaponReference: true,
          remainingBullets: true,
          shootingState: true,
          reloadingState: true,
          triggerState: true,
        },
        caller: {
          gameThreadDispatch: true,
          allowlistedMethods: [...CALL_METHODS],
          objectPreValidation: true,
          objectPostValidation: true,
          directReturnCapture: true,
          idempotentRetry: true,
          arbitraryReflectionCall: false,
        },
        events: {
          actionStarted: true,
          actionEnded: true,
          reloadStarted: true,
          reloadCompleted: true,
          transport: 'hook_plus_state_transition_sampling',
          directDelegateBinding: false,
        },
        gameAutomation: {
          launch: process.platform === 'win32',
          windowDetection: process.platform === 'win32',
          windowCapture: process.platform === 'win32',
          foregroundInput: process.platform === 'win32',
          inputScope: 'configured_palworld_executable_only',
          arbitraryWindowControl: false,
        },
      },
      availability: status,
      warnings: status.online ? [] : ['Capabilities are installed but the UE4SS adapter is offline.'],
      errors: [],
    };
  }

  private async getStatus(): Promise<Record<string, unknown>> {
    const [status, gameWindow] = await Promise.all([
      this.getStatusSnapshot(),
      this.windowController.getStatus(),
    ]);
    return {
      success: true,
      operation: 'get_status',
      runtimeOnline: status.online,
      configuration: {
        configured: this.configuration.configured,
        source: this.configuration.source,
        ipcDirectory: this.configuration.ipcDirectory,
        gameExecutable: this.configuration.gameExecutable,
      },
      adapter: status,
      gameWindow,
      warnings: status.online ? [] : ['Palworld or the UE4SS runtime adapter is not currently online.'],
      errors: [],
    };
  }

  private async launchGame(args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const waitMs = integerArgument(args, 'window_wait_ms', 30_000, 0, 120_000);
    if (!Number.isFinite(waitMs)) {
      return errorResult(
        'launch_game',
        'invalid_window_wait',
        'window_wait_ms must be an integer',
      );
    }
    return this.normalizeWindowResult(
      'launch_game',
      await this.windowController.launch(waitMs),
    );
  }

  private async getGameWindow(): Promise<Record<string, unknown>> {
    return this.normalizeWindowResult(
      'get_game_window',
      await this.windowController.getStatus(),
    );
  }

  private async waitForGameWindow(
    args: Record<string, unknown>,
  ): Promise<Record<string, unknown>> {
    const waitMs = integerArgument(args, 'window_wait_ms', 30_000, 250, 120_000);
    if (!Number.isFinite(waitMs)) {
      return errorResult(
        'wait_for_game_window',
        'invalid_window_wait',
        'window_wait_ms must be an integer',
      );
    }
    return this.normalizeWindowResult(
      'wait_for_game_window',
      await this.windowController.waitForWindow(waitMs),
    );
  }

  private async captureGameWindow(
    args: Record<string, unknown>,
  ): Promise<Record<string, unknown>> {
    const focusBeforeCapture = booleanArgument(
      args,
      'focus_before_capture',
      true,
    );
    if (focusBeforeCapture === undefined) {
      return errorResult(
        'capture_game_window',
        'invalid_focus_option',
        'focus_before_capture must be a boolean',
      );
    }
    return this.normalizeWindowResult(
      'capture_game_window',
      await this.windowController.capture(focusBeforeCapture),
    );
  }

  private async focusGameWindow(): Promise<Record<string, unknown>> {
    return this.normalizeWindowResult(
      'focus_game_window',
      await this.windowController.focus(),
    );
  }

  private async pressGameKey(
    args: Record<string, unknown>,
  ): Promise<Record<string, unknown>> {
    const key = stringArgument(args, 'key');
    if (!key || !PALWORLD_GAME_KEYS.includes(key as PalworldGameKey)) {
      return errorResult(
        'press_game_key',
        'key_not_allowlisted',
        `key must be one of: ${PALWORLD_GAME_KEYS.join(', ')}`,
      );
    }
    const holdMs = integerArgument(args, 'key_hold_ms', 80, 20, 2_000);
    if (!Number.isFinite(holdMs)) {
      return errorResult(
        'press_game_key',
        'invalid_key_hold',
        'key_hold_ms must be an integer',
      );
    }
    return this.normalizeWindowResult(
      'press_game_key',
      await this.windowController.pressKey(key as PalworldGameKey, holdMs),
    );
  }

  private async pressGameKeys(args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const keys = args.keys;
    const holdMs = args.key_hold_ms ?? 80;
    if (!Array.isArray(keys) || keys.length < 1 || keys.length > 3
      || new Set(keys).size !== keys.length
      || !keys.every((key: unknown) => typeof key === 'string' && PALWORLD_GAME_KEYS.includes(key as PalworldGameKey))) {
      return errorResult('press_game_keys', 'keys_not_allowlisted', 'keys must contain 1-3 unique allowlisted keys');
    }
    if (typeof holdMs !== 'number' || !Number.isInteger(holdMs) || holdMs < 20 || holdMs > 2_000) {
      return errorResult('press_game_keys', 'invalid_key_hold', 'key_hold_ms must be an integer between 20 and 2000');
    }
    return this.normalizeWindowResult('press_game_keys', await this.windowController.pressKeys(keys as PalworldGameKey[], holdMs));
  }

  private async holdGameMouse(args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const buttons = args.mouse_buttons;
    const holdMs = args.mouse_hold_ms ?? 80;
    const x = args.x_normalized ?? 0.5;
    const y = args.y_normalized ?? 0.5;
    if (!Array.isArray(buttons) || buttons.length < 1 || buttons.length > 2
      || new Set(buttons).size !== buttons.length
      || !buttons.every((button: unknown) => button === 'LEFT' || button === 'RIGHT')) {
      return errorResult('hold_game_mouse', 'mouse_buttons_not_allowlisted', 'mouse_buttons must contain 1-2 unique LEFT/RIGHT buttons');
    }
    if (typeof holdMs !== 'number' || !Number.isInteger(holdMs) || holdMs < 20 || holdMs > 2_000) {
      return errorResult('hold_game_mouse', 'invalid_mouse_hold', 'mouse_hold_ms must be an integer between 20 and 2000');
    }
    if (typeof x !== 'number' || typeof y !== 'number' || !Number.isFinite(x) || !Number.isFinite(y)
      || x < 0 || x > 1 || y < 0 || y > 1) {
      return errorResult('hold_game_mouse', 'invalid_mouse_position', 'normalized coordinates must be finite numbers between 0 and 1');
    }
    return this.normalizeWindowResult('hold_game_mouse', await this.windowController.holdMouse(buttons as ('LEFT' | 'RIGHT')[], holdMs, x, y));
  }

  private async clickGameWindow(
    args: Record<string, unknown>,
  ): Promise<Record<string, unknown>> {
    const xNormalized = numberArgument(args, 'x_normalized', Number.NaN);
    const yNormalized = numberArgument(args, 'y_normalized', Number.NaN);
    const clickCount = integerArgument(args, 'click_count', 1, 1, 2);
    if (!Number.isFinite(xNormalized)
      || !Number.isFinite(yNormalized)
      || xNormalized < 0
      || xNormalized > 1
      || yNormalized < 0
      || yNormalized > 1) {
      return errorResult(
        'click_game_window',
        'invalid_click_position',
        'x_normalized and y_normalized must be numbers between 0 and 1',
      );
    }
    if (!Number.isFinite(clickCount)) {
      return errorResult(
        'click_game_window',
        'invalid_click_count',
        'click_count must be 1 or 2',
      );
    }
    return this.normalizeWindowResult(
      'click_game_window',
      await this.windowController.click(xNormalized, yNormalized, clickCount),
    );
  }

  private normalizeWindowResult(
    operation: string,
    result: PalworldWindowResult,
  ): Record<string, unknown> {
    const rawError = isRecord(result.error) ? result.error : undefined;
    const code = typeof rawError?.code === 'string'
      ? rawError.code
      : 'palworld_window_operation_failed';
    const message = typeof rawError?.message === 'string'
      ? rawError.message
      : 'Palworld window operation did not complete successfully';
    return {
      ...result,
      success: result.success,
      operation,
      scope: {
        executable: this.configuration.gameExecutable,
        arbitraryWindowControl: false,
      },
      warnings: [],
      errors: result.success ? [] : [{ code, message }],
    };
  }

  private async getStatusSnapshot(): Promise<Record<string, unknown> & { online: boolean }> {
    const status = await this.client.getStatus();
    return {
      ...status,
      configured: this.configuration.configured,
      heartbeat: status.heartbeat ? nestProtocolRecord(status.heartbeat) : null,
    };
  }

  private async getWorldState(
    args: Record<string, unknown>,
  ): Promise<Record<string, unknown>> {
    const timeoutMs = integerArgument(args, 'timeout_ms', 5_000, 250, 15_000);
    if (!Number.isFinite(timeoutMs)) {
      return errorResult(
        'get_world_state',
        'invalid_timeout',
        'timeout_ms must be an integer',
      );
    }
    return this.requestRuntime({ operation: 'get_world_state' }, timeoutMs);
  }

  private async waitForWorldReady(
    args: Record<string, unknown>,
  ): Promise<Record<string, unknown>> {
    const waitMs = integerArgument(args, 'world_wait_ms', 60_000, 250, 300_000);
    const pollIntervalMs = integerArgument(
      args,
      'poll_interval_ms',
      500,
      250,
      5_000,
    );
    if (!Number.isFinite(waitMs) || !Number.isFinite(pollIntervalMs)) {
      return errorResult(
        'wait_for_world_ready',
        'invalid_world_wait_options',
        'world_wait_ms and poll_interval_ms must be integers',
      );
    }

    const startedAt = Date.now();
    let attempts = 0;
    let lastObservation: Record<string, unknown> | null = null;
    while (Date.now() - startedAt < waitMs) {
      const remainingMs = waitMs - (Date.now() - startedAt);
      const status = await this.getStatusSnapshot();
      if (status.online && remainingMs >= 250) {
        attempts += 1;
        lastObservation = await this.requestRuntime(
          { operation: 'get_world_state' },
          Math.min(5_000, remainingMs),
        );
        if (lastObservation.success === true) {
          return {
            ...lastObservation,
            success: true,
            operation: 'wait_for_world_ready',
            elapsedMs: Date.now() - startedAt,
            attempts,
          };
        }
      } else {
        lastObservation = {
          success: false,
          operation: 'get_world_state',
          runtimeOnline: false,
        };
      }
      const elapsedMs = Date.now() - startedAt;
      if (elapsedMs >= waitMs) break;
      await delay(Math.min(pollIntervalMs, waitMs - elapsedMs));
    }

    return {
      ...errorResult(
        'wait_for_world_ready',
        'world_ready_timeout',
        `Palworld did not expose a valid player world within ${waitMs} ms`,
      ),
      elapsedMs: Date.now() - startedAt,
      attempts,
      lastObservation,
    };
  }

  private async inspectGlider(args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const timeoutMs = integerArgument(args, 'timeout_ms', 5_000, 250, 15_000);
    if (!Number.isFinite(timeoutMs)) {
      return errorResult('inspect_glider', 'invalid_timeout', 'timeout_ms must be an integer');
    }
    return this.requestRuntime({ operation: 'inspect_glider' }, timeoutMs);
  }

  private async inspectOwnedRoster(args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const offset = args.roster_offset ?? 0;
    const limit = args.roster_limit ?? 64;
    if (typeof offset !== 'number' || !Number.isInteger(offset) || offset < 0 || offset > 4096
      || typeof limit !== 'number' || !Number.isInteger(limit) || limit < 1 || limit > 64) {
      return errorResult('inspect_owned_roster', 'invalid_roster_range', 'roster_offset must be 0-4096 and roster_limit must be 1-64');
    }
    const timeoutMs = integerArgument(args, 'timeout_ms', 5_000, 250, 15_000);
    if (!Number.isFinite(timeoutMs)) return errorResult('inspect_owned_roster', 'invalid_timeout', 'timeout_ms must be an integer');
    return this.requestRuntime({ operation: 'inspect_owned_roster', roster_offset: offset, roster_limit: limit }, timeoutMs);
  }

  private async inspectCharacter(args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const characterId = this.readCharacterId(args);
    if (!characterId.ok) return characterId.error;
    const timeoutMs = integerArgument(args, 'timeout_ms', 5_000, 250, 15_000);
    if (!Number.isFinite(timeoutMs)) {
      return errorResult('inspect_character', 'invalid_timeout', 'timeout_ms must be an integer');
    }
    return this.requestRuntime({
      operation: 'inspect_character',
      character_id: characterId.value,
    }, timeoutMs);
  }

  private async inspectActor(
    args: Record<string, unknown>,
  ): Promise<Record<string, unknown>> {
    const actorClass = stringArgument(args, 'actor_class');
    if (!actorClass || !/^[A-Za-z_][A-Za-z0-9_]{0,119}$/.test(actorClass)) {
      return errorResult(
        'inspect_actor',
        'invalid_actor_class',
        'actor_class must be a 1-120 character Unreal class identifier',
      );
    }

    const rawProperties = args.properties;
    if (rawProperties !== undefined && !Array.isArray(rawProperties)) {
      return errorResult(
        'inspect_actor',
        'invalid_properties',
        'properties must be an array of Unreal property identifiers',
      );
    }
    const properties = rawProperties ?? [];
    if (properties.length > 16
      || properties.some((value) =>
        typeof value !== 'string'
          || !/^[A-Za-z_][A-Za-z0-9_]{0,79}$/.test(value))) {
      return errorResult(
        'inspect_actor',
        'invalid_properties',
        'properties accepts at most 16 identifiers of 1-80 characters',
      );
    }
    const uniqueProperties = [...new Set(properties)];
    const timeoutMs = integerArgument(args, 'timeout_ms', 5_000, 250, 15_000);
    if (!Number.isFinite(timeoutMs)) {
      return errorResult(
        'inspect_actor',
        'invalid_timeout',
        'timeout_ms must be an integer',
      );
    }
    return this.requestRuntime({
      operation: 'inspect_actor',
      actor_class: actorClass,
      property_names: uniqueProperties.join(','),
    }, timeoutMs);
  }

  private async callMethod(args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const characterId = this.readCharacterId(args);
    if (!characterId.ok) return characterId.error;
    const method = stringArgument(args, 'method');
    if (!method || !CALL_METHODS.includes(method as CallMethod)) {
      return errorResult(
        'call_method',
        'method_not_allowlisted',
        `method must be one of: ${CALL_METHODS.join(', ')}`,
      );
    }
    const targetSelector = stringArgument(args, 'target_selector', 'current_action_target');
    if (method === 'AttackForEnemy' && targetSelector !== 'current_action_target') {
      return errorResult(
        'call_method',
        'target_selector_not_allowed',
        'AttackForEnemy currently accepts only current_action_target',
      );
    }

    const providedKey = stringArgument(args, 'idempotency_key');
    const idempotencyKey = providedKey || randomUUID();
    if (!/^[A-Za-z0-9_.:-]{1,128}$/.test(idempotencyKey)) {
      return errorResult(
        'call_method',
        'invalid_idempotency_key',
        'idempotency_key must be 1-128 characters using letters, digits, dot, underscore, colon, or hyphen',
      );
    }
    const timeoutMs = integerArgument(args, 'timeout_ms', 8_000, 250, 20_000);
    if (!Number.isFinite(timeoutMs)) {
      return errorResult('call_method', 'invalid_timeout', 'timeout_ms must be an integer');
    }

    const result = await this.requestRuntime({
      operation: 'call_method',
      character_id: characterId.value,
      method,
      target_selector: targetSelector ?? 'current_action_target',
      idempotency_key: idempotencyKey,
    }, timeoutMs);
    return {
      ...result,
      idempotencyKey,
    };
  }

  private async subscribeEvents(args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const characterId = this.readCharacterId(args);
    if (!characterId.ok) return characterId.error;
    const eventTypes = this.readEventTypes(args);
    if (!eventTypes.ok) return eventTypes.error;
    return this.events.subscribe(characterId.value, eventTypes.value);
  }

  private async pollEvents(args: Record<string, unknown>): Promise<Record<string, unknown>> {
    const subscriptionId = stringArgument(args, 'subscription_id');
    if (!subscriptionId) {
      return errorResult('poll_events', 'subscription_id_required', 'subscription_id is required');
    }
    const maxEvents = integerArgument(args, 'max_events', 50, 1, 200);
    const waitMs = integerArgument(args, 'wait_ms', 0, 0, 5_000);
    if (!Number.isFinite(maxEvents) || !Number.isFinite(waitMs)) {
      return errorResult('poll_events', 'invalid_poll_options', 'max_events and wait_ms must be integers');
    }
    return this.events.poll(subscriptionId, maxEvents, waitMs);
  }

  private unsubscribeEvents(args: Record<string, unknown>): Record<string, unknown> {
    const subscriptionId = stringArgument(args, 'subscription_id');
    if (!subscriptionId) {
      return errorResult('unsubscribe_events', 'subscription_id_required', 'subscription_id is required');
    }
    return this.events.unsubscribe(subscriptionId);
  }

  private async requestRuntime(
    request: ProtocolRecord,
    timeoutMs: number,
  ): Promise<Record<string, unknown>> {
    try {
      const receipt = await this.client.request(request, timeoutMs);
      const nested = nestProtocolRecord(receipt.fields);
      const success = receipt.fields.success === true;
      const errorCode = typeof receipt.fields['error.code'] === 'string'
        ? receipt.fields['error.code']
        : 'runtime_operation_failed';
      const errorMessage = typeof receipt.fields['error.message'] === 'string'
        ? receipt.fields['error.message']
        : 'UE4SS runtime operation did not complete successfully';
      return {
        ...nested,
        success,
        transport: {
          requestId: receipt.requestId,
          roundTripMs: receipt.roundTripMs,
          protocolVersion: 1,
        },
        warnings: [],
        errors: success ? [] : [{ code: errorCode, message: errorMessage }],
      };
    } catch (error) {
      if (error instanceof RuntimeTransportError) {
        return errorResult(
          String(request.operation ?? 'runtime_request'),
          error.code,
          error.message,
          error.details,
        );
      }
      return errorResult(
        String(request.operation ?? 'runtime_request'),
        'runtime_transport_failure',
        error instanceof Error ? error.message : String(error),
      );
    }
  }

  private readCharacterId(args: Record<string, unknown>):
    | { ok: true; value: string }
    | { ok: false; error: Record<string, unknown> } {
    const value = stringArgument(args, 'character_id', 'GrassBoss');
    if (!value || !/^[A-Za-z0-9_]{1,80}$/.test(value)) {
      return {
        ok: false,
        error: errorResult(
          String(args.operation ?? 'unknown'),
          'invalid_character_id',
          'character_id must be 1-80 letters, digits, or underscores',
        ),
      };
    }
    return { ok: true, value };
  }

  private readEventTypes(args: Record<string, unknown>):
    | { ok: true; value: RuntimeEventType[] }
    | { ok: false; error: Record<string, unknown> } {
    const defaultTypes: RuntimeEventType[] = [
      'action_started',
      'action_ended',
      'reload_started',
      'reload_completed',
    ];
    const raw = args.event_types;
    if (raw === undefined) return { ok: true, value: defaultTypes };
    if (!Array.isArray(raw) || raw.length === 0) {
      return {
        ok: false,
        error: errorResult('subscribe_events', 'invalid_event_types', 'event_types must be a non-empty array'),
      };
    }
    const values = raw.filter((value): value is RuntimeEventType =>
      typeof value === 'string' && RUNTIME_EVENT_TYPES.includes(value as RuntimeEventType));
    if (values.length !== raw.length) {
      return {
        ok: false,
        error: errorResult(
          'subscribe_events',
          'unsupported_event_type',
          `Supported event types: ${RUNTIME_EVENT_TYPES.join(', ')}`,
        ),
      };
    }
    return { ok: true, value: [...new Set(values)] };
  }
}
