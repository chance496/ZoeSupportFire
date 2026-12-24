"""Read the property layout of a Palworld build straight from its executable.

    python make_usmap.py <Palworld-Win64-Shipping.exe> <previous.usmap> <new.usmap>

Nothing of the game is run. The Unreal code generator leaves one record per
class, struct, enum and property in the executable's read-only data; this reads
those records and writes them as an uncompressed .usmap. Types that exist only
in blueprints are not in the executable and are copied from the previous
mapping. It also prints every native Pal class whose fields changed: look there
first for the parents of the mod's blueprints after a game update. Needs numpy.
"""
import struct
import sys

import numpy as np

TYPES = ['ByteProperty', 'BoolProperty', 'IntProperty', 'FloatProperty', 'ObjectProperty', 'NameProperty',
         'DelegateProperty', 'DoubleProperty', 'ArrayProperty', 'StructProperty', 'StrProperty', 'TextProperty',
         'InterfaceProperty', 'MulticastDelegateProperty', 'WeakObjectProperty', 'LazyObjectProperty',
         'AssetObjectProperty', 'SoftObjectProperty', 'UInt64Property', 'UInt32Property', 'UInt16Property',
         'Int64Property', 'Int16Property', 'Int8Property', 'MapProperty', 'SetProperty', 'EnumProperty',
         'FieldPathProperty', 'OptionalProperty', 'Utf8StrProperty', 'AnsiStrProperty']
# EPropertyGenFlags of UE 5.1 -> stored type
KINDS = {0: 'ByteProperty', 1: 'Int8Property', 2: 'Int16Property', 3: 'IntProperty', 4: 'Int64Property',
         5: 'UInt16Property', 6: 'UInt32Property', 7: 'UInt64Property', 10: 'FloatProperty', 11: 'DoubleProperty',
         12: 'BoolProperty', 13: 'SoftObjectProperty', 14: 'WeakObjectProperty', 15: 'LazyObjectProperty',
         16: 'SoftObjectProperty', 17: 'ObjectProperty', 18: 'ObjectProperty', 19: 'InterfaceProperty',
         20: 'NameProperty', 21: 'StrProperty', 22: 'ArrayProperty', 23: 'MapProperty', 24: 'SetProperty',
         25: 'StructProperty', 26: 'DelegateProperty', 27: 'MulticastDelegateProperty',
         28: 'MulticastDelegateProperty', 29: 'TextProperty', 30: 'EnumProperty', 31: 'FieldPathProperty',
         32: 'DoubleProperty'}
INNER = {22: 1, 23: 2, 24: 1, 30: 1}  # records that precede a container's own record


class Image:
    """The executable laid out as it would be in memory."""

    def __init__(self, path):
        raw = open(path, 'rb').read()
        pe = struct.unpack_from('<I', raw, 0x3C)[0]
        count, table = struct.unpack_from('<H', raw, pe + 6)[0], pe + 24 + struct.unpack_from('<H', raw, pe + 20)[0]
        self.timestamp = struct.unpack_from('<I', raw, pe + 8)[0]
        self.base = struct.unpack_from('<Q', raw, pe + 48)[0]
        self.size = struct.unpack_from('<I', raw, pe + 80)[0]
        data = bytearray(self.size)
        self.text, self.tables = None, []
        for i in range(count):
            at = table + 40 * i
            name = raw[at:at + 8].rstrip(b'\0')
            size, start, stored, where = struct.unpack_from('<IIII', raw, at + 8)
            data[start:start + min(stored, max(size, stored))] = raw[where:where + stored][:self.size - start]
            if self.text is None and struct.unpack_from('<I', raw, at + 36)[0] & 0x20000000:
                self.text = (start, size)
            if name in (b'.rdata', b'.data'):
                self.tables.append((start, size))
        self.data = bytes(data)
        at, length = struct.unpack_from('<II', raw, pe + 24 + 112 + 24)
        self.functions = np.frombuffer(self.data[at:at + length], dtype='<u4').reshape(-1, 3)

    def u32(self, at): return struct.unpack_from('<I', self.data, at)[0]
    def u64(self, at): return struct.unpack_from('<Q', self.data, at)[0]

    def pointer(self, at):
        value = self.u64(at)
        return value - self.base if self.base < value < self.base + self.size else None

    def text_at(self, at):
        if at is None: return None
        end = self.data.find(b'\0', at, at + 260)
        value = self.data[at:end] if end > at else b''
        return value.decode() if value and all(32 <= c < 127 for c in value) else None

    def wide_text_at(self, at):
        out = []
        while at + 1 < self.size and len(out) < 220:
            code = self.data[at] | self.data[at + 1] << 8
            if code == 0: break
            if not 33 <= code < 127: return None
            out.append(chr(code)); at += 2
        return ''.join(out) or None

    def function_end(self, at):
        i = int(np.searchsorted(self.functions[:, 0], at, side='right')) - 1
        return int(self.functions[i, 1]) if i >= 0 and self.functions[i, 0] == at else at + 0x60

    def params_of(self, function):
        """A Z_Construct function loads the address of its params record into RDX."""
        at = self.data.find(b'\x48\x8D\x15', function, min(self.function_end(function), function + 0x80))
        return at + 7 + struct.unpack_from('<i', self.data, at + 3)[0] if at >= 0 else None

    def words(self):
        """Every pointer-sized word of the data tables with masks: points to code / to data / is zero."""
        code = (self.base + self.text[0], self.base + sum(self.text))
        data = (self.base + self.tables[0][0], self.base + sum(self.tables[-1]))
        for start, size in self.tables:
            word = np.frombuffer(self.data[start:start + size // 8 * 8], dtype='<u8')
            yield start, word, (word >= code[0]) & (word < code[1]), (word >= data[0]) & (word < data[1]), word == 0


def read_layout(image):
    classes, structs, enums, owner = {}, {}, {}, {}
    for start, word, code, data, _ in image.words():
        for i in np.nonzero(code[:-4] & code[1:-3] & data[2:-2] & data[3:-1])[0]:
            name = image.wide_text_at(int(word[i + 2]) - image.base)
            if not name or len(name) < 2: continue
            make, static = int(word[i]) - image.base, int(word[i + 1]) - image.base
            params = image.params_of(make)
            if params is None or params + 0x60 > image.size: continue
            if image.text_at(image.pointer(params + 24)) == name and image.u64(params + 32) < 0x100000:
                structs.setdefault(name, params); owner[make] = name
            elif name[0] in 'UAIF' and image.pointer(params) is not None and image.u32(params + 56) < 16 \
                    and image.u32(params + 64) < 4096:
                classes.setdefault(name[1:], params); owner[make] = owner[static] = name[1:]
    for start, word, code, data, zero in image.words():
        shape = code[:-8] & (code[1:-7] | zero[1:-7]) & (code[2:-6] | zero[2:-6]) & data[3:-5] \
            & (word[4:-4] > 0) & (word[4:-4] < 0x100000) & (word[5:-3] > 0) & (word[5:-3] <= 64) & (data[6:-2] | zero[6:-2])
        for i in np.nonzero(shape)[0]:
            name, count, align = image.text_at(int(word[i + 3]) - image.base), int(word[i + 7]) & 0xFFFFFFFF, int(word[i + 5])
            if name and count <= 4096 and not align & (align - 1) and (not count or data[i + 6]):
                structs.setdefault(name, start + int(i) * 8)
        shape = code[:-6] & (code[1:-5] | zero[1:-5]) & data[2:-4] & data[3:-3] & data[4:-2]
        for i in np.nonzero(shape)[0]:
            name, cpp = image.text_at(int(word[i + 2]) - image.base), image.text_at(int(word[i + 3]) - image.base)
            count, at = int(word[i + 5]) & 0xFFFFFFFF, int(word[i + 4]) - image.base
            if not name or not cpp or not 0 < count < 5000 or not (cpp.endswith(name) or '::' in cpp): continue
            values = []
            for k in range(count):
                text = image.text_at(image.pointer(at + 16 * k)) if at + 16 * k + 16 <= image.size else None
                if text is None: values = None; break
                values.append((text.split('::')[-1], struct.unpack_from('<q', image.data, at + 16 * k + 8)[0]))
            if values: enums.setdefault(name, values)

    enum_names = {}

    def struct_name(function):
        if function is None: return None
        if function not in owner:
            params = image.params_of(function)
            owner[function] = image.text_at(image.pointer(params + 24)) if params is not None else None
        return owner[function]

    def enum_name(function):
        if function is None: return None
        if function not in enum_names:
            params = image.params_of(function)
            names = [image.text_at(image.pointer(params + 8 * k)) for k in range(2, 6)] if params is not None else []
            enum_names[function] = next((n for n in names if n), None)
        return enum_names[function]

    def properties(at, count):
        records, out = [image.pointer(at + 8 * i) for i in range(count)], []

        def take():
            record = records.pop()
            kind = image.u32(record + 24) & 0x3F
            inner = [take()[2] for _ in range(INNER.get(kind, 0))]
            stored, reference = KINDS[kind], image.pointer(record + 64)
            if kind == 25: stored = (stored, struct_name(reference))
            elif kind == 30: stored = (stored, inner[0], enum_name(reference))
            elif kind == 0 and enum_name(reference): stored = ('EnumProperty', ('ByteProperty',), enum_name(reference))
            else: stored = (stored, *inner)
            return image.u32(record + 32), image.text_at(image.pointer(record)), stored
        while records: out.append(take())
        return out[::-1]

    schemas = {}
    for name, params in classes.items():
        count = image.u32(params + 60 + 4)
        parents = image.pointer(params + 24) if image.u32(params + 56) else None
        schemas[name.removeprefix('DEPRECATED_')] = (
            owner.get(image.pointer(parents)) if parents else None, properties(image.pointer(params + 40), count))
    for name, params in structs.items():
        schemas[name] = (struct_name(image.pointer(params + 8)), properties(image.pointer(params + 48), image.u32(params + 56)))
    return schemas, enums


def read_usmap(path):
    data, at = open(path, 'rb').read(), 0

    def take(form):
        nonlocal at
        value = struct.unpack_from('<' + form, data, at)[0]; at += struct.calcsize('<' + form)
        return value
    if take('H') != 0x30C4 or take('B') != 4 or take('i') != 0 or take('B') != 0:
        raise SystemExit('the previous mapping must be an uncompressed version 4 .usmap')
    at += 8
    names, enums, schemas = [], {}, {}
    for _ in range(take('I')):
        size = take('H'); names.append(data[at:at + size].decode()); at += size
    for _ in range(take('I')):
        name = names[take('I')]
        enums[name] = [(value, names[take('I')].split('::')[-1])[::-1] for value in (take('q') for _ in range(take('H')))]

    def kind():
        name = TYPES[take('B')]
        if name == 'EnumProperty': return name, kind(), names[take('I')]
        if name == 'StructProperty': return name, names[take('I')]
        if name in ('ArrayProperty', 'SetProperty', 'OptionalProperty'): return name, kind()
        if name == 'MapProperty': return name, kind(), kind()
        return (name,)
    for _ in range(take('I')):
        name, parent = names[take('I')], take('I')
        total, stored = take('H'), take('H')
        fields = [(take('H'), take('B'), names[take('I')], kind()) for _ in range(stored)]
        schemas.setdefault(name, (names[parent] if parent != 0xFFFFFFFF else None, total, fields))
    return schemas, enums


def write_usmap(path, schemas, enums):
    numbers = {}

    def number(name): return numbers.setdefault(name, len(numbers))

    def kind(value):
        name, out = value[0], bytes([TYPES.index(value[0])])
        if name == 'EnumProperty': return out + kind(value[1]) + struct.pack('<I', number(value[2]))
        if name == 'StructProperty': return out + struct.pack('<I', number(value[1] or 'None'))
        return out + b''.join(kind(inner) for inner in value[1:])
    body = bytearray(struct.pack('<I', len(enums)))
    for name, values in enums.items():
        body += struct.pack('<IH', number(name), len(values))
        for text, value in values: body += struct.pack('<qI', value, number(text))
    body += struct.pack('<I', len(schemas))
    for name, (parent, total, fields) in schemas.items():
        body += struct.pack('<IIHH', number(name), number(parent) if parent else 0xFFFFFFFF, total, len(fields))
        for index, dim, field, stored in fields: body += struct.pack('<HBI', index, dim, number(field)) + kind(stored)
    names = b''.join(struct.pack('<H', len(name.encode())) + name.encode() for name in numbers)
    data = struct.pack('<I', len(numbers)) + names + bytes(body)
    open(path, 'wb').write(struct.pack('<HBiBII', 0x30C4, 4, 0, 0, len(data), len(data)) + data)


def main(executable, previous, target):
    image = Image(executable)
    native, enums = read_layout(image)
    old_schemas, old_enums = read_usmap(previous)
    schemas = {}
    for name, (parent, fields) in native.items():
        index, stored = 0, []
        for dim, field, kind in fields: stored.append((index, dim, field, kind)); index += dim
        schemas[name] = (parent, index, stored)
    for name, (parent, total, fields) in old_schemas.items():
        if name not in schemas: schemas[name] = (parent, total, fields); continue
        before, after = [f[2] for f in fields], [f[2] for f in schemas[name][2]]
        if name.startswith('Pal') and [f.lower() for f in before] != [f.lower() for f in after]:
            print(f'changed {name}: +{[f for f in after if f not in before]} -{[f for f in before if f not in after]}')
    for name, values in old_enums.items(): enums.setdefault(name, values)
    write_usmap(target, schemas, enums)
    print(f'build timestamp=0x{image.timestamp:08X} size=0x{image.size:08X}: {len(native)} native types, '
          f'{len(schemas)} in total, {len(enums)} enums -> {target}')


if __name__ == '__main__':
    if len(sys.argv) != 4: raise SystemExit(__doc__)
    main(*sys.argv[1:])
