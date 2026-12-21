#!/usr/bin/env python3
"""
process_data.py (우아놀이터)
입력: data/raw/playgrounds.json (어린이놀이시설 8.5만), data/raw/safety.json (안전검사 이력 60만)
출력: _data_src/places_{시도}.json (시도별 샤드), _data_src/summary.json (검색 인덱스는 Jekyll 플러그인이 생성)

- 폐쇄(clsgYmd)된 시설은 제외한다.
- 같은 주소(법정동코드+주소)의 놀이시설은 한 '장소'로 묶는다 (아파트 단지·공원 등).
- 시설마다 안전검사 이력(설치검사·정기시설검사)을 붙인다.
"""
import hashlib, json, re, sys
from collections import Counter, defaultdict
from datetime import date
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
ROOT = Path(__file__).parent.parent
RAW = ROOT / "data" / "raw"
OUT = ROOT / "_data_src"
OUT.mkdir(parents=True, exist_ok=True)

SIDO = {
    "서울특별시": "서울", "부산광역시": "부산", "대구광역시": "대구", "인천광역시": "인천", "광주광역시": "광주",
    "대전광역시": "대전", "울산광역시": "울산", "세종특별자치시": "세종", "경기도": "경기",
    "강원특별자치도": "강원", "강원도": "강원", "충청북도": "충북", "충청남도": "충남",
    "전북특별자치도": "전북", "전라북도": "전북", "전라남도": "전남", "경상북도": "경북", "경상남도": "경남",
    "제주특별자치도": "제주",
}
CITY_WITH_GU = re.compile(r"시$")


def parse_region(rgn):
    """'경기도 수원시 장안구 연무동' -> ('경기', '수원시 장안구', '연무동')"""
    t = (rgn or "").split()
    if len(t) < 2:
        return None
    sido_full, rest = t[0], t[1:]
    if sido_full == "전남광주통합특별시":
        sido = "광주" if rest[0].endswith("구") else "전남"
    else:
        sido = SIDO.get(sido_full)
    if not sido:
        return None
    sg = rest[0]
    i = 1
    if sg.endswith("시") and len(rest) > 1 and rest[1].endswith("구"):
        sg = rest[0] + " " + rest[1]
        i = 2
    dong = rest[i] if len(rest) > i else "기타"
    return sido, sg, dong


def slugify(s):
    s = re.sub(r"[^\w가-힣]+", "-", s).strip("-")
    return s[:28].strip("-")


def ymd_ok(s):
    return bool(s) and len(s) == 8 and s.isdigit()


def common_prefix_name(names):
    names = [re.sub(r"\s+", " ", n).strip() for n in names if n]
    if len(names) == 1:
        return names[0]
    toks = [n.split(" ") for n in names]
    pre = []
    for parts in zip(*toks):
        if len(set(parts)) == 1:
            pre.append(parts[0])
        else:
            break
    cand = " ".join(pre)
    if len(cand) < 3:  # 띄어쓰기 없는 이름: 글자 단위 공통 접두
        a, b = min(names), max(names)
        k = 0
        while k < len(a) and a[k] == b[k]:
            k += 1
        cand = a[:k].strip()
    cand = re.sub(r"[\s\d\-_·.,(\[]+$", "", cand)
    if len(cand) < 3:  # 공통 이름이 없으면 가장 먼저 설치된 시설 이름 + 외 N곳
        return "%s 외 %d곳" % (names[0], len(names) - 1)
    if not re.search(r"놀이|공원|키즈|시설|광장|유원|랜드", cand):
        cand += " 놀이터"
    return cand


def main():
    today = date.today()
    pg = json.loads((RAW / "playgrounds.json").read_text(encoding="utf-8"))
    sf_file = RAW / "safety.json"
    if not sf_file.exists():
        sf_file = RAW / "safety.partial.json"
        print("경고: safety.json 이 아직 없어 부분 데이터로 처리합니다")
    sf_raw = json.loads(sf_file.read_text(encoding="utf-8"))
    sf_raw = sf_raw["rows"] if isinstance(sf_raw, dict) else sf_raw

    hist = defaultdict(list)
    for r in sf_raw:
        if ymd_ok(r.get("inspYmd") or ""):
            hist[r["pfctSn"]].append([
                "E1" if r.get("inspKndCd") == "E001" else "E2",
                r["inspYmd"], 1 if r.get("passYn") == "Y" else 0,
                r.get("vldYmd") or "", 1 if r.get("rnspYn") == "Y" else 0,
            ])
    for v in hist.values():
        v.sort(key=lambda x: x[1])

    groups = defaultdict(list)
    skipped = Counter()
    for r in pg:
        if r.get("clsgYmd"):
            skipped["폐쇄"] += 1
            continue
        reg = parse_region(r.get("rgnCdNm"))
        if not reg:
            skipped["지역불명"] += 1
            continue
        addr = (r.get("ronaAddr") or r.get("lotnoAddr") or "").strip()
        base = re.sub(r"^\S+\s*", "", addr)  # 시도 표기가 달라도 같은 키가 되도록 첫 토큰 제거
        key = (r.get("rgnCd") or "") + "|" + (base if base else "SN" + r["pfctSn"])
        groups[key].append((r, reg))

    shards = defaultdict(list)
    used = Counter()
    for key, rows in groups.items():
        r0, (sido, sg, dong) = rows[0]
        fac = []
        for r, _ in rows:
            fac.append({
                "sn": r["pfctSn"], "n": (r.get("pfctNm") or "").strip(),
                "d": r.get("instlYmd") or "", "ban": 1 if r.get("operYnCdNm") == "이용금지" else 0,
                "in": 1 if r.get("idrodrCdNm") == "실내" else 0, "ri": 1 if r.get("wowaStylRideCdNm") == "포함" else 0,
                "ar": r.get("fcar") or "", "du": 1 if r.get("dutyCdNm") == "의무" else 0,
                "pv": 1 if r.get("prvtPblcYnCdNm") == "민간" else 0,
                "pl": r.get("instlPlaceCdNm") or "", "h": hist.get(r["pfctSn"], []),
            })
        fac.sort(key=lambda f: (f["d"] or "99999999", f["n"]))
        name = common_prefix_name([f["n"] for f in fac])
        types = Counter(f["pl"] for f in fac if f["pl"])
        ptype = types.most_common(1)[0][0] if types else "기타"
        addr = (r0.get("ronaAddr") or r0.get("lotnoAddr") or "").strip()
        lats = [float(r["latCrtsVl"]) for r, _ in rows if r.get("latCrtsVl") and 32 < float(r["latCrtsVl"] or 0) < 40]
        lngs = [float(r["lotCrtsVl"]) for r, _ in rows if r.get("lotCrtsVl") and 123 < float(r["lotCrtsVl"] or 0) < 133]
        h = hashlib.md5(key.encode("utf-8")).hexdigest()[:6]
        slug = (slugify(name) + "-" + h) if slugify(name) else h
        used[slug] += 1
        shards[sido].append({
            "s": slug, "n": name, "t": ptype, "do": sido, "sg": sg, "dn": dong, "a": addr,
            "z": r0.get("zip") or "",
            "la": round(sum(lats) / len(lats), 6) if lats else 0, "lo": round(sum(lngs) / len(lngs), 6) if lngs else 0,
            "f": fac,
        })

    dup = [s for s, c in used.items() if c > 1]
    assert not dup, dup[:5]

    for f in OUT.glob("places_*.json"):
        f.unlink()
    total_places = total_fac = 0
    for sido, items in sorted(shards.items()):
        items.sort(key=lambda p: (p["sg"], p["dn"], p["n"]))
        (OUT / f"places_{sido}.json").write_text(json.dumps(items, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        total_places += len(items)
        total_fac += sum(len(p["f"]) for p in items)
    (OUT / "summary.json").write_text(json.dumps({"places": total_places, "facilities": total_fac, "built": today.isoformat(),
                                                    "sidos": {k: len(v) for k, v in shards.items()}}, ensure_ascii=False), encoding="utf-8")
    print("제외:", dict(skipped))
    print("장소", total_places, "시설", total_fac, "안전검사 이력 보유 시설", sum(1 for p in sum(shards.values(), []) for f in p["f"] if f["h"]))
    print("시도별:", {k: len(v) for k, v in sorted(shards.items(), key=lambda kv: -len(kv[1]))})
    sizes = Counter(min(len(p["f"]), 6) for p in sum(shards.values(), []))
    print("장소당 시설 수 분포:", sorted(sizes.items()))


if __name__ == "__main__":
    main()
