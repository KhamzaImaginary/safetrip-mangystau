"""Sacred-site etiquette pack (content/sacred_rules.json) and its merge into the KB."""
import json

from conftest import REPO
from test_telegram import _post

from safetrip.assistant import Assistant
from safetrip.content import merge_pack
from safetrip.data import load_dataset

PACK = json.loads((REPO / "content" / "sacred_rules.json").read_text(encoding="utf-8"))


def test_pack_is_complete_and_sourced():
    assert PACK["pack"] == "sacred_rules" and len(PACK["places"]) == 5
    urls = {s["id"]: s["url"] for s in PACK["sources"]}
    for rule in PACK["general"]:
        assert all(rule[lang] for lang in ("ru", "kk", "en"))
        assert rule["sources"] and all(urls[k].startswith("https://") for k in rule["sources"])
    for p in PACK["places"]:
        assert p["type"] == "sacred" and p["coordinates"]
        assert all(p["fields"]["rules"][lang] for lang in ("ru", "kk", "en"))


def test_merge_adds_sites_and_links_nearby_osm_sacred_places():
    ds = load_dataset(REPO / "data")
    near = PACK["places"][1]["coordinates"]                          # Shopan-Ata
    ds.places["osm:n1"] = {"id": "osm:n1", "type": "sacred", "names": {"ru": ["Мечеть"], "kk": ["Мешіт"], "en": ["Mosque"]},
                           "coordinates": [near[0] + 0.005, near[1]], "fields": {}}
    r = merge_pack(ds, PACK)
    assert len(r["added"]) == 5 and r["linked"] == ["osm:n1"]
    assert ds.places["osm:n1"]["fields"]["rules"]["en"].startswith("By tradition")
    a = Assistant(ds)
    for q, lang, ref in [("Как себя вести в Бекет-Ата?", "ru", "kb:place:sacred:beket-ata#rules"),
                         ("Шақпақ ата ережелері қандай?", "kk", "kb:place:sacred:shakpak-ata#rules"),
                         ("What is the dress code at Karaman-Ata?", "en", "kb:place:sacred:karaman-ata#rules")]:
        ans, _ = a.ask({"qid": "q", "question": q})
        assert ans["lang"] == lang and ans["citations"] == [ref] and not ans.get("abstained"), ans


def test_content_endpoints(tmp_path):
    import threading
    from http.server import ThreadingHTTPServer
    import urllib.request
    from safetrip.server import App, make_handler
    app = App(load_dataset(REPO / "data"))
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), make_handler(app))
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{httpd.server_address[1]}"
    try:
        with urllib.request.urlopen(base + "/content/sacred_rules", timeout=5) as r:
            pack = json.loads(r.read())
        assert pack["version"] == PACK["version"]
        code, r = _post(base + "/content/pack", pack)
        assert code == 200 and len(r["added"]) == 5
        code, r = _post(base + "/ask", {"qid": "q", "question": "Rules at Sultan-Epe?"})
        assert r["citations"] == ["kb:place:sacred:sultan-epe#rules"]
        code, r = _post(base + "/content/pack", {"nope": 1})
        assert code == 400
    finally:
        httpd.shutdown()
