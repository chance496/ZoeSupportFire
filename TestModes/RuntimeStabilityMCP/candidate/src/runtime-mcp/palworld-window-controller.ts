import { execFile } from 'node:child_process';
import { existsSync } from 'node:fs';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';

const execFileAsync = promisify(execFile);

export const PALWORLD_GAME_KEYS = [
  'ENTER',
  'ESCAPE',
  'SPACE',
  'TAB',
  'UP',
  'DOWN',
  'LEFT',
  'RIGHT',
  'W',
  'A',
  'S',
  'D',
  'E',
  'F',
  'R',
  'Q',
  'C',
  'LEFTSHIFT',
  'LEFTCONTROL',
] as const;

export type PalworldGameKey = typeof PALWORLD_GAME_KEYS[number];
export type PalworldWindowResult = Record<string, unknown> & {
  success: boolean;
  operation: string;
};

export interface PalworldWindowController {
  getStatus(): Promise<PalworldWindowResult>;
  launch(waitMs: number): Promise<PalworldWindowResult>;
  waitForWindow(waitMs: number): Promise<PalworldWindowResult>;
  capture(focusBeforeCapture: boolean): Promise<PalworldWindowResult>;
  focus(): Promise<PalworldWindowResult>;
  pressKey(key: PalworldGameKey, holdMs: number): Promise<PalworldWindowResult>;
  pressKeys(keys: PalworldGameKey[], holdMs: number): Promise<PalworldWindowResult>;
  holdMouse(buttons: ('LEFT' | 'RIGHT')[], holdMs: number, x: number, y: number): Promise<PalworldWindowResult>;
  click(
    xNormalized: number,
    yNormalized: number,
    clickCount: number,
  ): Promise<PalworldWindowResult>;
}

export type PowerShellPalworldWindowControllerOptions = {
  gameExecutable: string;
  controlScriptPath?: string;
  steamAppId?: string;
};

function defaultControlScriptPath(): string {
  const moduleDirectory = path.dirname(fileURLToPath(import.meta.url));
  return path.resolve(
    moduleDirectory,
    '..',
    '..',
    'scripts',
    'palworld-window-control.ps1',
  );
}

function failure(
  operation: string,
  code: string,
  message: string,
  details?: unknown,
): PalworldWindowResult {
  return {
    success: false,
    operation,
    error: {
      code,
      message,
      ...(details === undefined ? {} : { details }),
    },
  };
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function delay(milliseconds: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, milliseconds));
}

export class PowerShellPalworldWindowController implements PalworldWindowController {
  private readonly gameExecutable: string;
  private readonly controlScriptPath: string;
  private readonly steamAppId: string;

  constructor(options: PowerShellPalworldWindowControllerOptions) {
    this.gameExecutable = path.resolve(options.gameExecutable);
    this.controlScriptPath = path.resolve(
      options.controlScriptPath ?? defaultControlScriptPath(),
    );
    this.steamAppId = options.steamAppId ?? '1623730';
  }

  async getStatus(): Promise<PalworldWindowResult> {
    return this.run('status');
  }

  async launch(waitMs: number): Promise<PalworldWindowResult> {
    const launched = await this.run('launch', [
      '-SteamAppId',
      this.steamAppId,
    ]);
    if (!launched.success || waitMs === 0) return launched;

    const waited = await this.waitForWindow(waitMs);
    return {
      ...launched,
      success: waited.success,
      operation: 'launch',
      windowWait: waited,
    };
  }

  async waitForWindow(waitMs: number): Promise<PalworldWindowResult> {
    const startedAt = Date.now();
    let lastStatus = await this.getStatus();
    while (Date.now() - startedAt < waitMs) {
      if (lastStatus.success
        && lastStatus.running === true
        && lastStatus.windowAvailable === true) {
        return {
          success: true,
          operation: 'wait_for_window',
          elapsedMs: Date.now() - startedAt,
          state: lastStatus,
        };
      }
      await delay(Math.min(500, Math.max(50, waitMs - (Date.now() - startedAt))));
      lastStatus = await this.getStatus();
    }
    return failure(
      'wait_for_window',
      'palworld_window_wait_timeout',
      `Palworld did not expose a controllable window within ${waitMs} ms`,
      { lastStatus },
    );
  }

  async capture(focusBeforeCapture: boolean): Promise<PalworldWindowResult> {
    const temporaryDirectory = await mkdtemp(
      path.join(os.tmpdir(), 'palworld-window-capture-'),
    );
    const outputPath = path.join(temporaryDirectory, 'palworld.png');
    try {
      const result = await this.run('capture', [
        '-OutputPath',
        outputPath,
        ...(focusBeforeCapture ? ['-FocusBeforeCapture'] : []),
      ], 20_000);
      if (!result.success) return result;

      const data = await readFile(outputPath);
      const publicResult: Record<string, unknown> = { ...result };
      delete publicResult.outputPath;
      return {
        ...publicResult,
        success: true,
        operation: 'capture',
        screenshot: {
          mimeType: 'image/png',
          data: data.toString('base64'),
          width: result.width,
          height: result.height,
        },
      };
    } catch (error) {
      return failure(
        'capture',
        'palworld_capture_read_failed',
        error instanceof Error ? error.message : String(error),
      );
    } finally {
      await rm(temporaryDirectory, { recursive: true, force: true });
    }
  }

  async focus(): Promise<PalworldWindowResult> {
    return this.run('focus');
  }

  async pressKey(
    key: PalworldGameKey,
    holdMs: number,
  ): Promise<PalworldWindowResult> {
    return this.run('press_key', [
      '-Key',
      key,
      '-HoldMs',
      String(holdMs),
    ]);
  }

  async pressKeys(keys: PalworldGameKey[], holdMs: number): Promise<PalworldWindowResult> {
    return this.run('press_keys', ['-KeysCsv', keys.join(','), '-HoldMs', String(holdMs)]);
  }

  async holdMouse(buttons: ('LEFT' | 'RIGHT')[], holdMs: number, x: number, y: number): Promise<PalworldWindowResult> {
    return this.run('hold_mouse', [
      '-MouseButtonsCsv', buttons.join(','), '-HoldMs', String(holdMs),
      '-XNormalized', String(x), '-YNormalized', String(y),
    ]);
  }

  async click(
    xNormalized: number,
    yNormalized: number,
    clickCount: number,
  ): Promise<PalworldWindowResult> {
    return this.run('click', [
      '-XNormalized',
      String(xNormalized),
      '-YNormalized',
      String(yNormalized),
      '-ClickCount',
      String(clickCount),
    ]);
  }

  private async run(
    operation: string,
    extraArguments: string[] = [],
    timeoutMs = 10_000,
  ): Promise<PalworldWindowResult> {
    if (process.platform !== 'win32') {
      return failure(
        operation,
        'windows_only_operation',
        'Palworld window control is available only on Windows',
      );
    }
    if (!existsSync(this.controlScriptPath)) {
      return failure(
        operation,
        'window_control_helper_missing',
        `Palworld window control helper was not found: ${this.controlScriptPath}`,
      );
    }

    try {
      const { stdout } = await execFileAsync(
        'powershell.exe',
        [
          '-NoProfile',
          '-NonInteractive',
          '-ExecutionPolicy',
          'Bypass',
          '-File',
          this.controlScriptPath,
          '-Operation',
          operation,
          '-ExpectedExecutable',
          this.gameExecutable,
          ...extraArguments,
        ],
        {
          windowsHide: true,
          timeout: timeoutMs,
          maxBuffer: 1024 * 1024,
        },
      );
      const lines = stdout
        .split(/\r?\n/u)
        .map((line) => line.trim())
        .filter((line) => line.length > 0);
      const payload = lines.at(-1);
      if (!payload) {
        return failure(
          operation,
          'window_control_empty_response',
          'Palworld window control helper returned no JSON response',
        );
      }
      const parsed: unknown = JSON.parse(payload);
      if (!isRecord(parsed) || typeof parsed.success !== 'boolean') {
        return failure(
          operation,
          'window_control_invalid_response',
          'Palworld window control helper returned an invalid response',
        );
      }
      return {
        ...parsed,
        success: parsed.success,
        operation,
      };
    } catch (error) {
      return failure(
        operation,
        'window_control_process_failed',
        error instanceof Error ? error.message : String(error),
      );
    }
  }
}
