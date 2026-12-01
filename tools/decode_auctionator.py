"""Decode Auctionator's saved price database (CBOR chunks per realm) to JSON for tools/replay.py. Needs cbor2."""
import sys, json, cbor2
from lupa import lua51
lua = lua51.LuaRuntime(encoding=None, unpack_returned_tuples=True)
src = open(sys.argv[1], "rb").read()
lua.execute(src)
db = lua.globals()[b"AUCTIONATOR_PRICE_DATABASE"]
out = {}
for realm, parts in db.items():
    if realm == b"__dbversion": continue
    items = {}
    if isinstance(parts, (bytes, bytearray)):
        parts_list = [parts]
    else:
        parts_list = [parts[i] for i in range(1, 10000) if parts[i] is not None]
    for raw in parts_list:
        if isinstance(raw, (bytes, bytearray)):
            data = cbor2.loads(bytes(raw))
            items.update(data)
    def norm(v):
        if isinstance(v, bytes): return v.decode("utf-8", "replace")
        if isinstance(v, dict): return {norm(k): norm(x) for k, x in v.items()}
        if isinstance(v, list): return [norm(x) for x in v]
        return v
    items = norm(items)
    out["realm%d" % len(out)] = items
    print("realm%d: %d entries" % (len(out) - 1, len(items)))
json.dump(out, open(sys.argv[2], "w"))
