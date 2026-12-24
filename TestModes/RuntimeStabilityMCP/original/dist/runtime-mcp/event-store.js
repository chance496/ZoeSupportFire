import { readdir, readFile, stat } from 'node:fs/promises';
import path from 'node:path';
import { randomUUID } from 'node:crypto';
import { decodeProtocolRecord, nestProtocolRecord, } from './line-protocol.js';
export const RUNTIME_EVENT_TYPES = [
    'action_started',
    'action_ended',
    'reload_started',
    'reload_completed',
    'reload_requested',
    'reload_animation_ended',
];
function encodeCursor(cursor) {
    return Buffer.from(JSON.stringify(cursor), 'utf8').toString('base64url');
}
function compareCursor(left, right) {
    if (left.mtimeMs !== right.mtimeMs)
        return left.mtimeMs - right.mtimeMs;
    return left.name.localeCompare(right.name);
}
async function delay(milliseconds) {
    await new Promise((resolve) => setTimeout(resolve, milliseconds));
}
export class RuntimeEventStore {
    eventsDirectory;
    subscriptions = new Map();
    constructor(eventsDirectory) {
        this.eventsDirectory = eventsDirectory;
    }
    async subscribe(characterId, eventTypes) {
        const files = await this.listEventFiles();
        const cursor = files.at(-1) ?? { mtimeMs: 0, name: '' };
        const subscription = {
            id: randomUUID(),
            characterId,
            eventTypes: new Set(eventTypes),
            cursor,
            createdAt: new Date().toISOString(),
        };
        this.subscriptions.set(subscription.id, subscription);
        return {
            success: true,
            operation: 'subscribe_events',
            subscriptionId: subscription.id,
            characterId,
            eventTypes: [...subscription.eventTypes],
            cursor: encodeCursor(cursor),
            createdAt: subscription.createdAt,
        };
    }
    async poll(subscriptionId, maxEvents, waitMs) {
        const subscription = this.subscriptions.get(subscriptionId);
        if (!subscription) {
            return {
                success: false,
                operation: 'poll_events',
                errors: [{ code: 'subscription_not_found', message: 'Unknown or expired subscription id' }],
            };
        }
        const deadline = Date.now() + waitMs;
        do {
            const result = await this.readAfter(subscription, maxEvents);
            if (result.events.length > 0 || Date.now() >= deadline) {
                return {
                    success: true,
                    operation: 'poll_events',
                    subscriptionId,
                    events: result.events,
                    eventCount: result.events.length,
                    cursor: encodeCursor(subscription.cursor),
                    timedOut: result.events.length === 0 && waitMs > 0,
                };
            }
            await delay(Math.min(50, Math.max(1, deadline - Date.now())));
        } while (Date.now() <= deadline);
        return {
            success: true,
            operation: 'poll_events',
            subscriptionId,
            events: [],
            eventCount: 0,
            cursor: encodeCursor(subscription.cursor),
            timedOut: waitMs > 0,
        };
    }
    unsubscribe(subscriptionId) {
        const removed = this.subscriptions.delete(subscriptionId);
        return {
            success: true,
            operation: 'unsubscribe_events',
            subscriptionId,
            removed,
        };
    }
    async readAfter(subscription, maxEvents) {
        const files = (await this.listEventFiles())
            .filter((entry) => compareCursor(entry, subscription.cursor) > 0);
        const events = [];
        for (const file of files) {
            const fields = decodeProtocolRecord(await readFile(file.path, 'utf8'));
            const eventType = fields.event_type;
            const characterId = fields.character_id;
            const matches = typeof eventType === 'string'
                && subscription.eventTypes.has(eventType)
                && characterId === subscription.characterId;
            subscription.cursor = { mtimeMs: file.mtimeMs, name: file.name };
            if (matches) {
                events.push(nestProtocolRecord(fields));
                if (events.length >= maxEvents)
                    break;
            }
        }
        return { events };
    }
    async listEventFiles() {
        let names;
        try {
            names = (await readdir(this.eventsDirectory)).filter((name) => name.endsWith('.rtm'));
        }
        catch (error) {
            if (error.code === 'ENOENT')
                return [];
            throw error;
        }
        const entries = await Promise.all(names.map(async (name) => {
            const filePath = path.join(this.eventsDirectory, name);
            const metadata = await stat(filePath);
            return { name, path: filePath, mtimeMs: metadata.mtimeMs };
        }));
        return entries.sort(compareCursor);
    }
}
//# sourceMappingURL=event-store.js.map