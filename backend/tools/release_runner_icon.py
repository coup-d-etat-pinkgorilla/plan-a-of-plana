"""Recognize the reviewed logo only in the Windows runner's IDI_APP_ICON resource."""
from hashlib import sha256
import struct


RING_ICON_SHA256 = {
    16: '9c61e383610bdd24ab97838ed6a79b717843f89e4fcecfad8c9bd9cb2e46a9a9',
    32: 'f3144bda9df1fa5ead668291311424bcebffb4cbef59bd520256ed96b9c7d4bc',
    48: 'bc508a449d7094c2f20a2785f7f6c2d746a3096afef9fed9e9626b63f44e1b24',
    256: '164a2745c30b09cf5bc2c1e910d6b977af4df00eebfa0e04ff57d6964bd51069',
}


def runner_icon_offsets(image, *, launcher=False):
    """Return approved PNG file offsets. Unsupported or incomplete layouts authorize none."""
    if image[:2] != b'MZ':
        return set()
    try:
        pe, = struct.unpack_from('<I', image, 0x3c)
        if image[pe:pe+4] != b'PE\0\0':
            return set()
        sections, = struct.unpack_from('<H', image, pe+6)
        opt_size, = struct.unpack_from('<H', image, pe+20)
        opt = pe+24
        magic, = struct.unpack_from('<H', image, opt)
        dirs = {0x10b:96, 0x20b:112}[magic]
        if dirs+24 > opt_size or struct.unpack_from('<I', image, opt+dirs-4)[0] < 3:
            return set()
        rva, size = struct.unpack_from('<II', image, opt+dirs+16)
        # Resource directory offsets are relative to the root. This runner's
        # resource data and directories must both fit in its file-backed region.
        for index in range(sections):
            address, length, start = struct.unpack_from('<III',image,opt+opt_size+40*index+12)
            if address <= rva and rva+size <= address+length:
                base = start+rva-address
                break
        else:
            return set()
        if base+size > len(image):
            return set()

        def resource(fmt, offset):
            if offset < 0 or offset+struct.calcsize(fmt) > size:
                raise ValueError('resource boundary')
            return struct.unpack_from(fmt,image,base+offset)

        def entries(offset):
            named, ids = resource('<HH',offset+12)
            rows = {}
            for i in range(ids):
                key, target = resource('<II',offset+16+8*(named+i))
                if key in rows:
                    raise ValueError('duplicate numeric resource')
                rows[key] = target
            return rows

        def children(node):
            if not node & 0x80000000:
                raise ValueError('expected resource directory')
            return entries(node & 0x7fffffff)

        def data(leaf):
            if leaf & 0x80000000:
                raise ValueError('expected resource data')
            at, count = resource('<II',leaf)
            offset = at-rva
            if offset < 0 or offset+count > size:
                raise ValueError('resource data boundary')
            return base+offset, count

        types = entries(0)
        groups = children(children(types[14])[32512 if launcher else 101])
        icons = children(types[3])
        language = 0 if launcher else 0x0409  # csc uses neutral resources; Runner.rc uses en-US.
        group, group_len = data(groups[language])
        if group_len != 6+14*4 or struct.unpack_from('<HHH',image,group) != (0,1,4):
            return set()
        positions = {}
        for i in range(4):
            width,height,_,_,_,_,count,icon_id = struct.unpack_from('<BBBBHHIH',image,group+6+i*14)
            side = width or 256
            pos, actual = data(children(icons[icon_id])[language])
            if width != height or count != actual or sha256(image[pos:pos+count]).hexdigest() != RING_ICON_SHA256.get(side):
                return set()
            positions[side] = pos
        return set(positions.values()) if positions.keys() == RING_ICON_SHA256.keys() else set()
    except (KeyError, ValueError, struct.error):
        return set()
