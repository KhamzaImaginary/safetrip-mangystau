"""Tiny .osm.pbf WRITER used only by the tests (to exercise the reader without
downloading anything). Writes zlib blobs, DenseNodes or plain Nodes, Ways."""
import struct
import zlib


def varint(n: int) -> bytes:
    if n < 0:
        n += 1 << 64
    out = bytearray()
    while True:
        b = n & 0x7F
        n >>= 7
        if n:
            out.append(b | 0x80)
        else:
            out.append(b)
            return bytes(out)


def zz(n: int) -> int:
    return (n << 1) ^ (n >> 63)


def key(fn, wt):
    return varint((fn << 3) | wt)


def f_varint(fn, n):
    return key(fn, 0) + varint(n)


def f_bytes(fn, b):
    return key(fn, 2) + varint(len(b)) + b


def packed(fn, nums):
    return f_bytes(fn, b"".join(varint(n) for n in nums))


def delta(nums):
    out, prev = [], 0
    for n in nums:
        out.append(zz(n - prev))
        prev = n
    return out


def blob(btype: str, payload: bytes) -> bytes:
    body = f_varint(2, len(payload)) + f_bytes(3, zlib.compress(payload))
    hdr = f_bytes(1, btype.encode()) + f_varint(3, len(body))
    return struct.pack(">I", len(hdr)) + hdr + body


def write_pbf(path, nodes, ways, *, dense=True, timestamp=None, granularity=100):
    """nodes: [(id, lon, lat, {tags})]; ways: [(id, [refs], {tags})]."""
    strings = [""]

    def s(x):
        if x not in strings:
            strings.append(x)
        return strings.index(x)

    def raw(deg):
        return int(round(deg * 1e9 / granularity))

    if dense:
        kv = []
        for _, _, _, tags in nodes:
            for k, v in tags.items():
                kv += [s(k), s(v)]
            kv.append(0)
        dn = (packed(1, delta([n[0] for n in nodes])) + packed(8, delta([raw(n[2]) for n in nodes]))
              + packed(9, delta([raw(n[1]) for n in nodes])) + packed(10, kv))
        node_group = f_bytes(2, dn)
    else:
        node_group = b""
        for nid, lon, lat, tags in nodes:
            ks = [s(k) for k in tags]
            vs = [s(v) for v in tags.values()]
            node_group += f_bytes(1, f_varint(1, zz(nid)) + (packed(2, ks) + packed(3, vs) if tags else b"")
                                  + f_varint(8, zz(raw(lat))) + f_varint(9, zz(raw(lon))))
    way_group = b""
    for wid, refs, tags in ways:
        ks = [s(k) for k in tags]
        vs = [s(v) for v in tags.values()]
        way_group += f_bytes(3, f_varint(1, wid) + packed(2, ks) + packed(3, vs) + packed(8, delta(refs)))
    st = b"".join(f_bytes(1, x.encode()) for x in strings)
    block = f_bytes(1, st) + f_bytes(2, node_group) + f_bytes(2, way_group)
    if granularity != 100:
        block += f_varint(17, granularity)
    header = f_bytes(4, b"OsmSchema-V0.6") + f_bytes(4, b"DenseNodes")
    if timestamp:
        header += f_varint(32, timestamp)
    with open(path, "wb") as fh:
        fh.write(blob("OSMHeader", header))
        fh.write(blob("OSMData", block))
