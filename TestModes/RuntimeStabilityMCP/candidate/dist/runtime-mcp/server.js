import { Server } from '@modelcontextprotocol/sdk/server/index.js';
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js';
import { CallToolRequestSchema, ListToolsRequestSchema, } from '@modelcontextprotocol/sdk/types.js';
import { PALWORLD_GAME_KEYS } from './palworld-window-controller.js';
import { PalworldRuntimeService } from './runtime-service.js';
const SERVER_NAME = 'palworld-ue4ss-runtime-mcp';
const SERVER_VERSION = '0.2.0';
const TOOL_NAME = 'palworld_runtime';
const TOOL_DEFINITION = {
    name: TOOL_NAME,
    title: 'Palworld UE4SS Runtime Inspector/Caller',
    description: 'Launch and control only the configured Palworld game window, capture its client area, inspect a live actor or party character, invoke one of three allowlisted methods exactly once on the game thread, and subscribe to action/reload runtime events. Actor inspection is read-only and accepts only class/property identifiers. Window input is fail-closed unless the configured Palworld executable owns the foreground window.',
    inputSchema: {
        type: 'object',
        additionalProperties: false,
        required: ['operation'],
        properties: {
            operation: {
                type: 'string',
                enum: [
                    'get_capabilities',
                    'get_status',
                    'launch_game',
                    'get_game_window',
                    'wait_for_game_window',
                    'capture_game_window',
                    'focus_game_window',
                    'press_game_key',
                    'press_game_keys',
                    'hold_game_mouse',
                    'click_game_window',
                    'get_world_state',
                    'wait_for_world_ready',
                    'inspect_actor',
                    'inspect_character',
                    'inspect_glider',
                    'inspect_owned_roster',
                    'call_method',
                    'subscribe_events',
                    'poll_events',
                    'unsubscribe_events',
                ],
            },
            character_id: {
                type: 'string',
                default: 'GrassBoss',
                description: 'Party character id. GrassBoss is Zoe.',
            },
            roster_offset: { type: 'integer', minimum: 0, maximum: 4096, default: 0 },
            roster_limit: { type: 'integer', minimum: 1, maximum: 64, default: 64 },
            actor_class: {
                type: 'string',
                pattern: '^[A-Za-z_][A-Za-z0-9_]{0,119}$',
                description: 'Simple Unreal class identifier for read-only inspect_actor, for example BP_ZSFHelicopterVisualProxy_C.',
            },
            properties: {
                type: 'array',
                maxItems: 16,
                uniqueItems: true,
                items: {
                    type: 'string',
                    pattern: '^[A-Za-z_][A-Za-z0-9_]{0,79}$',
                },
                description: 'Optional scalar property identifiers to read. Location and actor Tick enabled state are always included.',
            },
            method: {
                type: 'string',
                enum: ['OnStartOwnerAction', 'ReloadWeapon', 'AttackForEnemy'],
            },
            target_selector: {
                type: 'string',
                enum: ['current_action_target'],
                default: 'current_action_target',
            },
            idempotency_key: {
                type: 'string',
                description: 'Reuse the same key when retrying a call_method request to prevent a second in-game invocation.',
            },
            event_types: {
                type: 'array',
                items: {
                    type: 'string',
                    enum: [
                        'action_started',
                        'action_ended',
                        'reload_started',
                        'reload_completed',
                        'reload_requested',
                        'reload_animation_ended',
                    ],
                },
            },
            subscription_id: { type: 'string' },
            max_events: { type: 'integer', minimum: 1, maximum: 200, default: 50 },
            wait_ms: { type: 'integer', minimum: 0, maximum: 5000, default: 0 },
            timeout_ms: { type: 'integer', minimum: 250, maximum: 20000 },
            window_wait_ms: {
                type: 'integer',
                minimum: 0,
                maximum: 120000,
                default: 30000,
                description: 'How long launch_game or wait_for_game_window waits for the configured Palworld window.',
            },
            focus_before_capture: {
                type: 'boolean',
                default: true,
                description: 'Foreground the verified Palworld window before capturing its client area.',
            },
            key: {
                type: 'string',
                enum: PALWORLD_GAME_KEYS,
                description: 'Allowlisted key sent only after the configured Palworld window is foreground-verified.',
            },
            key_hold_ms: {
                type: 'integer',
                minimum: 20,
                maximum: 2000,
                default: 80,
            },
            keys: {
                type: 'array', minItems: 1, maxItems: 3, uniqueItems: true,
                items: { type: 'string', enum: PALWORLD_GAME_KEYS },
                description: 'Simultaneous allowlisted keys, released together after the bounded hold.',
            },
            mouse_buttons: {
                type: 'array', minItems: 1, maxItems: 2, uniqueItems: true,
                items: { type: 'string', enum: ['LEFT', 'RIGHT'] },
            },
            mouse_hold_ms: { type: 'integer', minimum: 20, maximum: 2000, default: 80 },
            x_normalized: {
                type: 'number',
                minimum: 0,
                maximum: 1,
                description: 'Horizontal click position inside the Palworld client area, normalized from 0 to 1.',
            },
            y_normalized: {
                type: 'number',
                minimum: 0,
                maximum: 1,
                description: 'Vertical click position inside the Palworld client area, normalized from 0 to 1.',
            },
            click_count: {
                type: 'integer',
                minimum: 1,
                maximum: 2,
                default: 1,
            },
            world_wait_ms: {
                type: 'integer',
                minimum: 250,
                maximum: 300000,
                default: 60000,
                description: 'How long wait_for_world_ready waits for a valid PalPlayerCharacter world.',
            },
            poll_interval_ms: {
                type: 'integer',
                minimum: 250,
                maximum: 5000,
                default: 500,
            },
        },
    },
    outputSchema: {
        type: 'object',
        required: ['success', 'operation'],
        properties: {
            success: { type: 'boolean' },
            operation: { type: 'string' },
        },
        additionalProperties: true,
    },
};
function isRecord(value) {
    return typeof value === 'object' && value !== null && !Array.isArray(value);
}
function prepareToolResult(result) {
    if (!isRecord(result.screenshot)
        || typeof result.screenshot.data !== 'string'
        || typeof result.screenshot.mimeType !== 'string') {
        return { structured: result };
    }
    const publicScreenshot = { ...result.screenshot };
    const image = {
        data: result.screenshot.data,
        mimeType: result.screenshot.mimeType,
    };
    delete publicScreenshot.data;
    return {
        structured: {
            ...result,
            screenshot: publicScreenshot,
        },
        image,
    };
}
export function createRuntimeMcpServer(service = new PalworldRuntimeService()) {
    const server = new Server({ name: SERVER_NAME, version: SERVER_VERSION }, { capabilities: { tools: {} } });
    server.setRequestHandler(ListToolsRequestSchema, async () => ({ tools: [TOOL_DEFINITION] }));
    server.setRequestHandler(CallToolRequestSchema, async (request) => {
        if (request.params.name !== TOOL_NAME) {
            const result = {
                success: false,
                operation: 'unknown',
                errors: [{ code: 'unknown_tool', message: `Unknown tool: ${request.params.name}` }],
            };
            return {
                content: [{ type: 'text', text: JSON.stringify(result) }],
                structuredContent: result,
                isError: true,
            };
        }
        const result = await service.execute(request.params.arguments ?? {});
        const prepared = prepareToolResult(result);
        const content = [
            {
                type: 'text',
                text: JSON.stringify(prepared.structured, null, 2),
            },
        ];
        if (prepared.image) {
            content.push({ type: 'image', ...prepared.image });
        }
        return {
            content,
            structuredContent: prepared.structured,
            isError: result.success === false,
        };
    });
    return server;
}
export async function startRuntimeMcpServer() {
    const server = createRuntimeMcpServer();
    const transport = new StdioServerTransport();
    await server.connect(transport);
    process.stderr.write(`${SERVER_NAME} ${SERVER_VERSION} started on stdio\n`);
}
