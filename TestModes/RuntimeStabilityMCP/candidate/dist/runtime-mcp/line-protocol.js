const FIELD_KEY = /^[A-Za-z0-9_.-]+$/;
const SAFE_BYTE = /^[A-Za-z0-9_.~-]$/;
function encodeBytes(value) {
    let encoded = '';
    for (const byte of Buffer.from(value, 'utf8')) {
        const character = String.fromCharCode(byte);
        encoded += SAFE_BYTE.test(character)
            ? character
            : `%${byte.toString(16).toUpperCase().padStart(2, '0')}`;
    }
    return encoded;
}
function decodeBytes(value) {
    const bytes = [];
    for (let index = 0; index < value.length;) {
        const character = value[index];
        if (character !== '%') {
            const code = value.charCodeAt(index);
            if (code > 0x7f) {
                throw new Error('Protocol contains an unescaped non-ASCII byte');
            }
            bytes.push(code);
            index += 1;
            continue;
        }
        const hex = value.slice(index + 1, index + 3);
        if (!/^[0-9A-Fa-f]{2}$/.test(hex)) {
            throw new Error(`Invalid percent escape at byte ${index}`);
        }
        bytes.push(Number.parseInt(hex, 16));
        index += 3;
    }
    return Buffer.from(bytes).toString('utf8');
}
export function encodeProtocolRecord(record) {
    const lines = [];
    for (const key of Object.keys(record).sort()) {
        if (!FIELD_KEY.test(key)) {
            throw new Error(`Invalid protocol field key: ${key}`);
        }
        const value = record[key];
        if (value === null) {
            lines.push(`${key}\tz\t`);
        }
        else if (typeof value === 'boolean') {
            lines.push(`${key}\tb\t${value ? 'true' : 'false'}`);
        }
        else if (typeof value === 'number') {
            if (!Number.isFinite(value)) {
                throw new Error(`Protocol number must be finite: ${key}`);
            }
            lines.push(`${key}\tn\t${value}`);
        }
        else {
            lines.push(`${key}\ts\t${encodeBytes(value)}`);
        }
    }
    return `${lines.join('\n')}\n`;
}
export function decodeProtocolRecord(payload) {
    const output = {};
    for (const line of payload.split(/\r?\n/)) {
        if (!line)
            continue;
        const firstTab = line.indexOf('\t');
        const secondTab = line.indexOf('\t', firstTab + 1);
        if (firstTab <= 0 || secondTab < 0) {
            throw new Error('Malformed protocol line');
        }
        const key = line.slice(0, firstTab);
        const kind = line.slice(firstTab + 1, secondTab);
        const raw = line.slice(secondTab + 1);
        if (!FIELD_KEY.test(key)) {
            throw new Error(`Invalid protocol field key: ${key}`);
        }
        if (Object.hasOwn(output, key)) {
            throw new Error(`Duplicate protocol field: ${key}`);
        }
        switch (kind) {
            case 's':
                output[key] = decodeBytes(raw);
                break;
            case 'b':
                if (raw !== 'true' && raw !== 'false') {
                    throw new Error(`Invalid boolean protocol value: ${key}`);
                }
                output[key] = raw === 'true';
                break;
            case 'n': {
                const value = Number(raw);
                if (!Number.isFinite(value) || raw.trim() === '') {
                    throw new Error(`Invalid numeric protocol value: ${key}`);
                }
                output[key] = value;
                break;
            }
            case 'z':
                if (raw !== '') {
                    throw new Error(`Null protocol value has a payload: ${key}`);
                }
                output[key] = null;
                break;
            default:
                throw new Error(`Unknown protocol scalar type: ${kind}`);
        }
    }
    return output;
}
function isUnsafePathSegment(segment) {
    return segment === '__proto__' || segment === 'prototype' || segment === 'constructor';
}
export function nestProtocolRecord(record) {
    const output = {};
    for (const [flatKey, value] of Object.entries(record)) {
        const path = flatKey.split('.');
        if (path.some(isUnsafePathSegment)) {
            throw new Error(`Unsafe nested protocol field: ${flatKey}`);
        }
        let cursor = output;
        for (let index = 0; index < path.length - 1; index += 1) {
            const segment = path[index];
            const existing = cursor[segment];
            if (existing === undefined) {
                const child = {};
                cursor[segment] = child;
                cursor = child;
            }
            else if (typeof existing === 'object' && existing !== null && !Array.isArray(existing)) {
                cursor = existing;
            }
            else {
                throw new Error(`Protocol field path collides at: ${flatKey}`);
            }
        }
        const leaf = path[path.length - 1];
        if (Object.hasOwn(cursor, leaf)) {
            throw new Error(`Protocol field path collides at: ${flatKey}`);
        }
        cursor[leaf] = value;
    }
    return output;
}
//# sourceMappingURL=line-protocol.js.map