import { mkdir, open, readFile, rename, rm, stat, } from 'node:fs/promises';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import { decodeProtocolRecord, encodeProtocolRecord, } from './line-protocol.js';
const PROTOCOL_VERSION = 1;
export class RuntimeTransportError extends Error {
    code;
    details;
    constructor(code, message, details = {}) {
        super(message);
        this.code = code;
        this.details = details;
        this.name = 'RuntimeTransportError';
    }
}
async function fileExists(filePath) {
    try {
        await stat(filePath);
        return true;
    }
    catch (error) {
        if (error.code === 'ENOENT')
            return false;
        throw error;
    }
}
async function delay(milliseconds) {
    await new Promise((resolve) => setTimeout(resolve, milliseconds));
}
export class FileRuntimeClient {
    ipcDirectory;
    eventsDirectory;
    heartbeatMaxAgeMs;
    pollIntervalMs;
    requestTimeoutMs;
    queue = Promise.resolve();
    constructor(options) {
        this.ipcDirectory = path.resolve(options.ipcDirectory);
        this.eventsDirectory = path.join(this.ipcDirectory, 'events');
        this.heartbeatMaxAgeMs = options.heartbeatMaxAgeMs ?? 2_500;
        this.pollIntervalMs = options.pollIntervalMs ?? 25;
        this.requestTimeoutMs = options.requestTimeoutMs ?? 8_000;
    }
    async ensureLayout() {
        await Promise.all([
            mkdir(this.ipcDirectory, { recursive: true }),
            mkdir(this.eventsDirectory, { recursive: true }),
            mkdir(path.join(this.ipcDirectory, 'responses'), { recursive: true }),
        ]);
    }
    async getStatus() {
        await this.ensureLayout();
        const heartbeatPath = path.join(this.ipcDirectory, 'heartbeat.rtm');
        try {
            const [heartbeatPayload, heartbeatStat] = await Promise.all([
                readFile(heartbeatPath, 'utf8'),
                stat(heartbeatPath),
            ]);
            const heartbeat = decodeProtocolRecord(heartbeatPayload);
            const heartbeatAgeMs = Math.max(0, Date.now() - heartbeatStat.mtimeMs);
            const protocolMatches = heartbeat.protocol_version === PROTOCOL_VERSION;
            return {
                configured: true,
                ipcDirectory: this.ipcDirectory,
                online: heartbeatAgeMs <= this.heartbeatMaxAgeMs && protocolMatches,
                heartbeatAgeMs,
                heartbeat,
                reason: protocolMatches
                    ? (heartbeatAgeMs <= this.heartbeatMaxAgeMs ? undefined : 'heartbeat_stale')
                    : 'protocol_version_mismatch',
            };
        }
        catch (error) {
            if (error.code === 'ENOENT') {
                return {
                    configured: true,
                    ipcDirectory: this.ipcDirectory,
                    online: false,
                    heartbeatAgeMs: null,
                    heartbeat: null,
                    reason: 'heartbeat_missing',
                };
            }
            return {
                configured: true,
                ipcDirectory: this.ipcDirectory,
                online: false,
                heartbeatAgeMs: null,
                heartbeat: null,
                reason: `heartbeat_invalid:${error instanceof Error ? error.message : String(error)}`,
            };
        }
    }
    async request(fields, timeoutMs = this.requestTimeoutMs) {
        return this.runExclusive(async () => {
            const status = await this.getStatus();
            if (!status.online) {
                throw new RuntimeTransportError('runtime_offline', 'The UE4SS runtime adapter heartbeat is not current', { status });
            }
            const requestPath = path.join(this.ipcDirectory, 'request.rtm');
            if (await fileExists(requestPath)) {
                throw new RuntimeTransportError('runtime_mailbox_busy', 'A previous runtime request is still waiting in the UE4SS mailbox', { requestPath });
            }
            const requestId = randomUUID();
            const responsePath = path.join(this.ipcDirectory, 'responses', `${requestId}.rtm`);
            const request = {
                ...fields,
                protocol_version: PROTOCOL_VERSION,
                request_id: requestId,
            };
            const temporaryPath = `${requestPath}.${requestId}.tmp`;
            const startedAt = Date.now();
            const handle = await open(temporaryPath, 'wx');
            try {
                await handle.writeFile(encodeProtocolRecord(request), 'utf8');
                await handle.sync();
            }
            finally {
                await handle.close();
            }
            await rename(temporaryPath, requestPath);
            const deadline = startedAt + timeoutMs;
            while (Date.now() <= deadline) {
                try {
                    const payload = await readFile(responsePath, 'utf8');
                    const response = decodeProtocolRecord(payload);
                    if (response.request_id !== requestId) {
                        throw new RuntimeTransportError('runtime_response_mismatch', 'UE4SS returned a response for a different request', { expected: requestId, actual: response.request_id });
                    }
                    await rm(responsePath, { force: true });
                    return {
                        fields: response,
                        requestId,
                        roundTripMs: Date.now() - startedAt,
                    };
                }
                catch (error) {
                    if (error.code !== 'ENOENT')
                        throw error;
                }
                await delay(this.pollIntervalMs);
            }
            const stillQueued = await fileExists(requestPath);
            throw new RuntimeTransportError('runtime_timeout', 'Timed out waiting for the UE4SS runtime receipt', {
                requestId,
                stillQueued,
                executionState: stillQueued ? 'not_yet_accepted' : 'unknown_after_acceptance',
                timeoutMs,
            });
        });
    }
    async runExclusive(operation) {
        const previous = this.queue;
        let release;
        this.queue = new Promise((resolve) => {
            release = resolve;
        });
        await previous;
        try {
            return await operation();
        }
        finally {
            release?.();
        }
    }
}
//# sourceMappingURL=file-runtime-client.js.map