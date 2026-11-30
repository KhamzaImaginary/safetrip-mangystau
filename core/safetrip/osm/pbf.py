"""Minimal, standard-library-only reader for OpenStreetMap .osm.pbf files.

Enough of the format (https://wiki.openstreetmap.org/wiki/PBF_Format) to cut a
region out of a country extract such as Geofabrik's kazakhstan-latest.osm.pbf:

* zlib-compressed and raw blobs (what Geofabrik and osmium write);
* DenseNodes and plain Nodes, Ways; Relations are skipped;
* granularity / lat_offset / lon_offset are honoured.

The file must be sorted (nodes before ways), which every Geofabrik extract is.
Nothing here depends on the rest of SafeTrip, so it can be swapped for pyosmium
later without touching the importer.

Speed: pure Python, one pass, roughly a few minutes for a ~200 MB country file
on a laptop. Only nodes inside the bounding box are kept in memory (compact
arrays, 16 bytes per node).
"""
from __future__ import annotations

import struct
import zlib
from array import array
from bisect import bisect_left
from dataclasses import dataclass, field
from itertools import accumulate
from pathlib import Path
from typing import Callable, Iterator


class PbfError(ValueError):
    pass


# ------------------------------------------------------------------ protobuf
def _varint(buf, pos: int) -> tuple[int, int]:
    result = shift = 0
    while True:
        b = buf[pos]
        pos += 1
        result |= (b & 0x7F) << shift
        if b < 0x80:
            return result, pos
        shift += 7


def fields(buf) -> Iterator[tuple[int, int, object]]:
    """(field number, wire type, value); length-delimited values are bytes."""
    pos, end = 0, len(buf)
    while pos < end:
        key, pos = _varint(buf, pos)
        fn, wt = key >> 3, key & 7
        if wt == 0:
            val, pos = _varint(buf, pos)
        elif wt == 2:
            ln, pos = _varint(buf, pos)
            val = buf[pos:pos + ln]
            pos += ln
        elif wt == 1:
            val = buf[pos:pos + 8]
            pos += 8
        elif wt == 5:
            val = buf[pos:pos + 4]
            pos += 4
        else:
            raise PbfError(f"unsupported protobuf wire type {wt}")
        yield fn, wt, val


def packed_varints(buf) -> list[int]:
    out: list[int] = []
    append = out.append
    result = shift = 0
    for b in buf:  # iterating bytes yields ints (fast path in CPython)
        if b < 0x80:
            append(result | (b << shift))
            result = shift = 0
        else:
            result |= (b & 0x7F) << shift
            shift += 7
    return out


def _zz(n: int) -> int:
    return (n >> 1) ^ -(n & 1)


def _i64(n: int) -> int:
    return n - (1 << 64) if n >= (1 << 63) else n


def packed_sint_delta(buf) -> list[int]:
    return list(accumulate(map(_zz, packed_varints(buf))))


# ------------------------------------------------------------------ results
@dataclass
class OsmWay:
    id: int
    tags: dict[str, str]
    refs: list[int]


@dataclass
class OsmPoi:
    kind: str                 # "node" | "way"
    id: int
    tags: dict[str, str]
    lon: float
    lat: float


@dataclass
class Extract:
    bbox: tuple[float, float, float, float]          # west, south, east, north
    node_ids: array = field(default_factory=lambda: array("q"))
    node_lat: array = field(default_factory=lambda: array("i"))   # 1e-7 degrees
    node_lon: array = field(default_factory=lambda: array("i"))
    ways: list[OsmWay] = field(default_factory=list)
    pois: list[OsmPoi] = field(default_factory=list)
    areas: list[OsmWay] = field(default_factory=list)   # coastline, water, built-up outlines (map look)
    timestamp: int | None = None                     # replication timestamp (unix s) from the header
    stats: dict = field(default_factory=dict)

    def coord(self, node_id: int) -> tuple[float, float] | None:
        """(lon, lat) of a kept node, or None when it lies outside the bbox."""
        i = bisect_left(self.node_ids, node_id)
        if i < len(self.node_ids) and self.node_ids[i] == node_id:
            return self.node_lon[i] / 1e7, self.node_lat[i] / 1e7
        return None


TagFilter = Callable[[dict], bool]


# ------------------------------------------------------------------ reader
def _blobs(path: Path):
    with open(path, "rb") as fh:
        while True:
            head = fh.read(4)
            if not head:
                return
            if len(head) < 4:
                raise PbfError("truncated file (blob header length)")
            (hlen,) = struct.unpack(">I", head)
            hdr = fh.read(hlen)
            btype, size = None, None
            for fn, _, v in fields(hdr):
                if fn == 1:
                    btype = bytes(v).decode()
                elif fn == 3:
                    size = v
            if size is None:
                raise PbfError("blob header without datasize")
            blob = fh.read(size)
            if len(blob) < size:
                raise PbfError("truncated file (blob)")
            yield btype, _inflate(blob), fh.tell()


def _inflate(blob: bytes) -> bytes:
    raw = zdata = None
    for fn, _, v in fields(blob):
        if fn == 1:
            raw = v
        elif fn == 3:
            zdata = v
        elif fn in (4, 5, 6, 7):
            raise PbfError("this .osm.pbf uses lzma/lz4/zstd compression; only zlib is supported "
                           "(Geofabrik files use zlib). Re-save it with: osmium cat in.osm.pbf -o out.osm.pbf")
    if raw is not None:
        return bytes(raw)
    if zdata is not None:
        return zlib.decompress(zdata)
    raise PbfError("empty blob")


def _tags(keys: list[int], vals: list[int], st: list[str]) -> dict[str, str]:
    return {st[k]: st[v] for k, v in zip(keys, vals)}


def read_extract(path: str | Path, bbox: tuple[float, float, float, float], *,
                 way_filter: TagFilter, poi_filter: TagFilter,
                 area_filter: TagFilter | None = None,
                 progress: Callable[[int, int], None] | None = None) -> Extract:
    """One pass over the file.

    Keeps: coordinates of every node inside `bbox`; ways matching `way_filter`
    that touch the bbox (refs outside are dropped by the caller); POIs (tagged
    nodes or ways) matching `poi_filter` inside the bbox, ways as centroids.
    """
    path = Path(path)
    west, south, east, north = bbox
    if not (west < east and south < north):
        raise PbfError(f"bad bbox {bbox}: expected west,south,east,north")
    ex = Extract(bbox=bbox)
    total = path.stat().st_size
    seen_ways = False
    sorted_ids = True
    last_id = -(1 << 62)
    n_nodes = n_ways = 0
    poi_way_refs: list[tuple[int, dict, list[int]]] = []

    for btype, data, pos in _blobs(path):
        if progress:
            progress(pos, total)
        if btype == "OSMHeader":
            for fn, _, v in fields(data):
                if fn == 4:
                    feat = bytes(v).decode()
                    if feat not in ("OsmSchema-V0.6", "DenseNodes", "HistoricalInformation"):
                        raise PbfError(f"unsupported required feature {feat!r}")
                elif fn == 32:
                    ex.timestamp = v
            continue
        if btype != "OSMData":
            continue

        st: list[str] = []
        groups = []
        gran, lat_off, lon_off = 100, 0, 0
        for fn, _, v in fields(data):
            if fn == 1:
                st = [bytes(s).decode("utf-8", "replace") for f2, _, s in fields(v) if f2 == 1]
            elif fn == 2:
                groups.append(v)
            elif fn == 17:
                gran = v
            elif fn == 19:
                lat_off = _i64(v)  # int64 (two's complement), not sint64
            elif fn == 20:
                lon_off = _i64(v)
        # raw-unit bbox (nanodegrees = offset + granularity * raw)
        lo_lat = (south * 1e9 - lat_off) / gran
        hi_lat = (north * 1e9 - lat_off) / gran
        lo_lon = (west * 1e9 - lon_off) / gran
        hi_lon = (east * 1e9 - lon_off) / gran
        to7 = gran / 100.0  # raw -> 1e-7 degrees

        def keep_node(nid, rlat, rlon, tags):
            nonlocal sorted_ids, last_id
            if seen_ways:
                raise PbfError("nodes after ways: the file is not sorted (run: osmium sort in.osm.pbf -o out.osm.pbf)")
            if nid < last_id:
                sorted_ids = False
            last_id = nid
            lat7 = int(round((lat_off / 100.0) + rlat * to7))
            lon7 = int(round((lon_off / 100.0) + rlon * to7))
            ex.node_ids.append(nid)
            ex.node_lat.append(lat7)
            ex.node_lon.append(lon7)
            if tags and poi_filter(tags):
                ex.pois.append(OsmPoi("node", nid, tags, lon7 / 1e7, lat7 / 1e7))

        for g in groups:
            for fn, _, v in fields(g):
                if fn == 2:  # DenseNodes
                    ids = lats = lons = None
                    kv = None
                    for f2, _, v2 in fields(v):
                        if f2 == 1:
                            ids = packed_sint_delta(v2)
                        elif f2 == 8:
                            lats = packed_sint_delta(v2)
                        elif f2 == 9:
                            lons = packed_sint_delta(v2)
                        elif f2 == 10:
                            kv = packed_varints(v2)
                    if not ids:
                        continue
                    n_nodes += len(ids)
                    j = 0
                    nkv = len(kv) if kv else 0
                    for i, (nid, rlat, rlon) in enumerate(zip(ids, lats, lons)):
                        inside = lo_lat <= rlat <= hi_lat and lo_lon <= rlon <= hi_lon
                        tags = None
                        if nkv:
                            if kv[j] == 0:
                                j += 1
                            else:
                                if inside:
                                    tags = {}
                                    while kv[j] != 0:
                                        tags[st[kv[j]]] = st[kv[j + 1]]
                                        j += 2
                                else:
                                    while kv[j] != 0:
                                        j += 2
                                j += 1
                        if inside:
                            keep_node(nid, rlat, rlon, tags)
                elif fn == 1:  # plain Node
                    nid = rlat = rlon = 0
                    keys: list[int] = []
                    vals: list[int] = []
                    for f2, _, v2 in fields(v):
                        if f2 == 1:
                            nid = _zz(v2)
                        elif f2 == 2:
                            keys = packed_varints(v2)
                        elif f2 == 3:
                            vals = packed_varints(v2)
                        elif f2 == 8:
                            rlat = _zz(v2)
                        elif f2 == 9:
                            rlon = _zz(v2)
                    n_nodes += 1
                    if lo_lat <= rlat <= hi_lat and lo_lon <= rlon <= hi_lon:
                        keep_node(nid, rlat, rlon, _tags(keys, vals, st) if keys else None)
                elif fn == 3:  # Way
                    if not seen_ways:
                        seen_ways = True
                        if not sorted_ids:  # unsorted node ids: sort the arrays once
                            order = sorted(range(len(ex.node_ids)), key=ex.node_ids.__getitem__)
                            ex.node_ids = array("q", (ex.node_ids[i] for i in order))
                            ex.node_lat = array("i", (ex.node_lat[i] for i in order))
                            ex.node_lon = array("i", (ex.node_lon[i] for i in order))
                    n_ways += 1
                    wid = 0
                    keys = vals = []
                    refs_buf = None
                    for f2, _, v2 in fields(v):
                        if f2 == 1:
                            wid = _i64(v2)
                        elif f2 == 2:
                            keys = packed_varints(v2)
                        elif f2 == 3:
                            vals = packed_varints(v2)
                        elif f2 == 8:
                            refs_buf = v2
                    if not keys or refs_buf is None:
                        continue
                    tags = _tags(keys, vals, st)
                    is_road, is_poi = way_filter(tags), poi_filter(tags)
                    is_area = bool(area_filter and area_filter(tags))
                    if not (is_road or is_poi or is_area):
                        continue
                    refs = packed_sint_delta(refs_buf)
                    if not any(ex.coord(r) for r in (refs[0], refs[len(refs) // 2], refs[-1])) and \
                            not any(ex.coord(r) for r in refs):
                        continue  # entirely outside the bbox
                    if is_road:
                        ex.ways.append(OsmWay(wid, tags, refs))
                    if is_poi:
                        poi_way_refs.append((wid, tags, refs))
                    if is_area:
                        ex.areas.append(OsmWay(wid, tags, refs))
                # fn == 4 relations, fn == 5 changesets: ignored

    for wid, tags, refs in poi_way_refs:
        pts = [c for c in (ex.coord(r) for r in refs) if c]
        if pts:
            ex.pois.append(OsmPoi("way", wid, tags, sum(p[0] for p in pts) / len(pts),
                                  sum(p[1] for p in pts) / len(pts)))
    ex.stats = {"nodes_read": n_nodes, "ways_read": n_ways, "nodes_in_bbox": len(ex.node_ids),
                "road_ways": len(ex.ways), "pois": len(ex.pois), "area_ways": len(ex.areas)}
    return ex
