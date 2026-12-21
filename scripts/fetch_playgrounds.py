#!/usr/bin/env python3
"""
fetch_playgrounds.py (우아놀이터) - 행정안전부 어린이놀이시설 정보(pfc3)·안전검사(sfty4) 수집
  data/raw/playgrounds.json  : 놀이시설 기본정보 (약 8.5만)
  data/raw/safety.json       : 안전검사 이력 (약 60만) - 시설별 최신 검사만 남겨 data/raw/safety_latest.json 로 저장
이어받기 지원(중간 저장). API 키는 환경변수 DATA_GO_KR_API_KEY (코드에 넣지 말 것).
주의: 이 API 의 페이지 파라미터는 pageIndex / recordCountPerPage (pageNo/numOfRows 는 무시되고 첫 10건만 반복).
"""
import json, os, sys, time, urllib.parse, urllib.request
from pathlib import Path

sys.stdout.reconfigure(encoding="utf-8")
KEY = os.environ.get("DATA_GO_KR_API_KEY") or sys.exit("환경변수 DATA_GO_KR_API_KEY 가 필요합니다")
ROOT = Path(__file__).parent.parent
RAW = ROOT / "data" / "raw"
RAW.mkdir(parents=True, exist_ok=True)
PG = "https://apis.data.go.kr/1741000/pfc3/getPfctInfo3"
SF = "https://apis.data.go.kr/1741000/sfty4/getSftyInsp4"
PER = 1000


def call(url, page):
    q = "serviceKey=%s&type=json&pageIndex=%d&recordCountPerPage=%d" % (KEY, page, PER)
    last = None
    for a in range(6):
        try:
            r = urllib.request.urlopen(urllib.request.Request(url + "?" + q, headers={"User-Agent": "Mozilla/5.0"}), timeout=90)
            b = json.loads(r.read().decode("utf-8"))["response"]["body"]
            return b
        except Exception as e:
            last = e
            time.sleep(2 + a * 3)
    raise RuntimeError("실패 page=%d %s" % (page, str(last)[:100]))


def fetch_all(url, out_name, keep=None):
    part = RAW / (out_name + ".partial.json")
    state = json.loads(part.read_text(encoding="utf-8")) if part.exists() else {"next": 1, "rows": []}
    b = call(url, state["next"])
    total_pages = int(b["totalPageCnt"])
    print(out_name, "총", b["totalCnt"], "건,", total_pages, "페이지, 이어받기 시작", state["next"], flush=True)
    page = state["next"]
    rows = state["rows"]
    first = True
    while page <= total_pages:
        if not first:
            b = call(url, page)
        first = False
        for it in b["items"]:
            rows.append(keep(it) if keep else it)
        if page % 10 == 0 or page == total_pages:
            part.write_text(json.dumps({"next": page + 1, "rows": rows}, ensure_ascii=False), encoding="utf-8")
            print(" ", out_name, page, "/", total_pages, len(rows), flush=True)
        page += 1
        time.sleep(0.35)
    (RAW / (out_name + ".json")).write_text(json.dumps(rows, ensure_ascii=False), encoding="utf-8")
    part.unlink(missing_ok=True)
    return rows


SF_KEEP = ("pfctSn", "inspKndCd", "inspKndCdNm", "inspYmd", "vldYmd", "passYn", "jgmtYmd", "rnspYn", "inspInstSeCdNm")


def main():
    if not (RAW / "playgrounds.json").exists():
        fetch_all(PG, "playgrounds")
    if not (RAW / "safety.json").exists():
        fetch_all(SF, "safety", keep=lambda it: {k: it.get(k) for k in SF_KEEP})
    print("완료")


if __name__ == "__main__":
    main()
