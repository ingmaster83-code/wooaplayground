# 우아놀이터 (wooaplayground.wooahouse.com)

전국 어린이놀이터(행안부 어린이놀이시설 8.5만건 중 폐쇄 제외 6.7만 시설 → 4.25만 장소)와 안전검사 이력(60만건)을 장소·동네·시군구·시도 단위로 보여주는 Jekyll 정적 사이트.

## 데이터 갱신
1. `DATA_GO_KR_API_KEY` 환경변수 설정 (키는 레포에 넣지 않음; 로컬은 hosppass/.env 의 API_KEY)
2. `python scripts/fetch_playgrounds.py` — 시설 86쪽 + 안전검사 604쪽 (약 1.5시간, 이어받기 지원). **페이지 파라미터는 pageIndex / recordCountPerPage** (pageNo/numOfRows는 무시됨)
3. `python scripts/process_data.py` → `_data_src/places_{시도}.json`
4. `JEKYLL_ENV=production bundle exec jekyll build` (약 5분, 4.6만 페이지, 약 700MB)

## 구조
- `_plugins/playground_generator.rb`: 장소 상세 `/place/{slug}/`, 시도/시군구/동 허브 `/region/…`, `/safety/`, `/search_index.json`, `/stats.json` 전부 생성
- 상태 판정: 시설별 최신 검사 기준 ok / soon(60일 이내 만료) / expired / fail / ban(이용금지) / none / nd
- 광고: `_includes/ad.html`, 플러그인 내 `ad` (production 에서만 실제 광고, 페이지당 최대 2개 + "광고" 라벨)
- 쿠팡 파트너스 없음 (AdSense 전용)
- 문의 메일: wooahouse02@gmail.com
- `NAVER_TOKEN_PLACEHOLDER` (`_layouts/default.html`): 네이버 서치어드바이저 사이트 소유확인 토큰으로 교체 필요
