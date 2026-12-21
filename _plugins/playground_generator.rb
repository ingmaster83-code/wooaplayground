# frozen_string_literal: true
# 우아놀이터 페이지 생성기
#  - /place/{slug}/                       : 놀이터(장소) 상세 (안전검사 이력 포함)
#  - /region/{시도}/ , /{시군구}/ , /{동}/ : 지역 허브 (서버 렌더링)
#  - /safety/                             : 전국 안전검사 현황
#  - /search/{시도}.json                  : 시도별 검색 인덱스 (홈 검색용)
# 입력: _data_src/places_{시도}.json (scripts/process_data.py 가 생성)
require 'json'
require 'cgi'
require 'date'
require 'digest'

module WooaPg
  module_function

  ST = {
    'fail' => ['최근 검사 불합격', 'st-bad'], 'expired' => ['유효기간 경과', 'st-bad'], 'ban' => ['이용금지', 'st-bad'],
    'soon' => ['유효기간 임박', 'st-soon'], 'ok' => ['검사 유효', 'st-ok'],
    'none' => ['등록된 검사 이력 없음', 'st-none'], 'nd' => ['검사 의무 대상 아님', 'st-none']
  }.freeze
  SEVERITY = %w[fail expired ban soon none ok nd].freeze
  SIDO_ORDER = %w[서울 경기 인천 부산 대구 광주 대전 울산 세종 강원 충북 충남 전북 전남 경북 경남 제주].freeze
  SIDO_FULL = {
    '서울' => '서울특별시', '경기' => '경기도', '인천' => '인천광역시', '부산' => '부산광역시', '대구' => '대구광역시',
    '광주' => '광주광역시', '대전' => '대전광역시', '울산' => '울산광역시', '세종' => '세종특별자치시', '강원' => '강원특별자치도',
    '충북' => '충청북도', '충남' => '충청남도', '전북' => '전북특별자치도', '전남' => '전라남도', '경북' => '경상북도',
    '경남' => '경상남도', '제주' => '제주특별자치도'
  }.freeze

  def h(s)
    CGI.escapeHTML(s.to_s)
  end

  def josa(word, with, without)
    last = word.to_s.gsub(/[^가-힣]/, '')[-1]
    batchim = last && ((last.ord - 0xAC00) % 28) != 0
    "#{word}#{batchim ? with : without}"
  end

  def comma(n)
    n.to_i.to_s.reverse.scan(/\d{1,3}/).join(',').reverse
  end

  def pdate(s)
    return nil unless s.to_s =~ /\A\d{8}\z/

    Date.strptime(s, '%Y%m%d')
  rescue ArgumentError
    nil
  end

  def kdate(s)
    d = pdate(s)
    d ? "#{d.year}년 #{d.month}월 #{d.day}일" : '-'
  end

  def kym(s)
    d = pdate(s)
    d ? "#{d.year}년 #{d.month}월" : nil
  end

  def pct(a, b)
    b.to_i.zero? ? 0 : (a * 100.0 / b).round
  end

  def slug_path(s)
    s.to_s.strip.gsub(/[^가-힣A-Za-z0-9]+/, '-').gsub(/\A-+|-+\z/, '')
  end

  def enc(s)
    CGI.escape(s.to_s).gsub('+', '%20')
  end

  def fstatus(f, today)
    return 'ban' if f['ban'] == 1

    hist = f['h']
    return(f['du'] == 1 ? 'none' : 'nd') if hist.empty?

    last = hist.last
    return 'fail' if last[2] == 0

    v = pdate(last[3])
    return 'ok' unless v

    d = (v - today).to_i
    d < 0 ? 'expired' : (d <= 60 ? 'soon' : 'ok')
  end

  def worst(sts)
    SEVERITY.find { |s| sts.include?(s) } || 'nd'
  end

  def badge(st)
    label, cls = ST[st]
    %(<span class="st #{cls}">#{label}</span>)
  end

  def url_region(sido, sg = nil, dong = nil)
    u = "/region/#{enc(sido)}/"
    u += "#{enc(slug_path(sg))}/" if sg
    u += "#{enc(dong)}/" if dong
    u
  end

  def url_place(p)
    "/place/#{enc(p['s'])}/"
  end

  def km(a, b)
    rad = Math::PI / 180
    x = (b[1] - a[1]) * rad * Math.cos((a[0] + b[0]) / 2 * rad)
    y = (b[0] - a[0]) * rad
    Math.sqrt(x * x + y * y) * 6371
  end

  # 장소 카드 한 줄
  def card(p)
    cnt = p['f'].size
    sub = "#{h(p['dn'])} · #{h(p['t'])}#{cnt > 1 ? " · 놀이시설 #{cnt}곳" : ''}"
    %(<a class="hub-card" href="#{url_place(p)}"><span class="hub-card-name">#{h(p['n'])}</span><span class="hub-card-sub">#{sub}</span><span class="hub-card-extra">#{badge(p['_st'])}</span></a>)
  end

  def stat_bar(counts, total)
    return '' if total.zero?

    cols = { 'ok' => '#22C55E', 'soon' => '#EAB308', 'bad' => '#EF4444', 'none' => '#D1D5DB' }
    segs = cols.map do |k, c|
      n = counts[k].to_i
      n.zero? ? '' : %(<i style="width:#{(n * 100.0 / total).round(2)}%;background:#{c}"></i>)
    end.join
    %(<div class="pg-bar" role="img" aria-label="안전검사 현황 막대">#{segs}</div>)
  end

  # 시설 상태를 4구간으로 묶어 집계 (ok / soon / bad / none)
  def bucket(st)
    case st
    when 'ok' then 'ok'
    when 'soon' then 'soon'
    when 'fail', 'expired', 'ban' then 'bad'
    else 'none'
    end
  end

  def tally(places)
    c = Hash.new(0)
    fac = 0
    places.each do |p|
      p['_fst'].each do |st|
        c[bucket(st)] += 1
        fac += 1
      end
    end
    [c, fac]
  end

  def legend(c, fac)
    "검사 유효 #{comma(c['ok'])} · 유효기간 임박 #{comma(c['soon'])} · 경과·불합격·이용금지 #{comma(c['bad'])} · 이력 없음·비대상 #{comma(c['none'])} (놀이시설 #{comma(fac)}곳 기준)"
  end
end

module Jekyll
  class PgPage < Page
    def initialize(site, dir, data, content, layout = 'pg')
      @site = site
      @base = site.source
      @dir = dir
      @name = 'index.html'
      process(@name)
      read_yaml(File.join(@base, '_layouts'), "#{layout}.html")
      self.data.merge!(data)
      self.data['layout'] = layout
      self.content = content
    end
  end

  class PgJson < Page
    def initialize(site, dir, name, json)
      @site = site
      @base = site.source
      @dir = dir
      @name = name
      process(@name)
      self.content = json
      self.data = { 'sitemap' => false }
    end
  end

  class PlaygroundGenerator < Generator
    safe true
    priority :normal
    W = WooaPg

    def generate(site)
      today = Date.today
      files = Dir[File.join(site.source, '_data_src', 'places_*.json')].sort
      places = files.flat_map { |f| JSON.parse(File.read(f, encoding: 'utf-8')) }
      Jekyll.logger.info 'PlaygroundGenerator:', "#{places.size}개 장소 로드"

      places.each do |p|
        p['_fst'] = p['f'].map { |f| W.fstatus(f, today) }
        p['_st'] = W.worst(p['_fst'])
      end

      tree = Hash.new { |h, k| h[k] = Hash.new { |h2, k2| h2[k2] = Hash.new { |h3, k3| h3[k3] = [] } } }
      places.each { |p| tree[p['do']][p['sg']][p['dn']] << p }

      @site = site
      @today = today
      @tree = tree
      @all = places

      places.each { |p| site.pages << place_page(site, p, tree) }
      tree.each do |sido, sgs|
        site.pages << sido_page(site, sido, sgs)
        sgs.each do |sg, dongs|
          site.pages << sg_page(site, sido, sg, dongs)
          dongs.each do |dn, list|
            next if dn == '기타' || list.size < 2

            site.pages << dong_page(site, sido, sg, dn, list, dongs)
          end
        end
      end
      site.pages << safety_page(site, tree)
      site.pages << home_stats_page(site)
      write_search_index(site, tree)
      Jekyll.logger.info 'PlaygroundGenerator:', '완료'
    end

    private

    def ad(label = nil)
      %(<div class="ad-slot"><div style="font-size:.7rem;color:#9CA3AF;text-align:center;margin-bottom:2px">광고</div>#{@ad_html ||= ad_html}</div>)
    end

    def ad_html
      return %(<div class="ad-placeholder">📢 광고 영역</div>) unless Jekyll.env == 'production'

      %(<ins class="adsbygoogle" style="display:block" data-ad-client="ca-pub-6464921081676309" data-ad-slot="7080296704" data-ad-format="auto" data-full-width-responsive="true"></ins><script>(adsbygoogle = window.adsbygoogle || []).push({});</script>)
    end

    # ───────── 장소 상세 ─────────
    def place_page(site, p, tree)
      sido, sg, dn = p['do'], p['sg'], p['dn']
      facs = p['f']
      n = facs.size
      dates = facs.map { |f| W.pdate(f['d']) }.compact
      first, last = dates.min, dates.max
      area = facs.sum { |f| f['ar'].to_s.to_f }
      private_n = facs.count { |f| f['pv'] == 1 }
      indoor_n = facs.count { |f| f['in'] == 1 }
      rides_n = facs.count { |f| f['ri'] == 1 }
      duty_n = facs.count { |f| f['du'] == 1 }
      counts = Hash.new(0)
      p['_fst'].each { |s| counts[s] += 1 }
      loc = "#{sido} #{sg} #{dn}"

      title = "#{p['n']} 안전검사·설치연도 (#{sg} #{dn})"
      desc = "#{loc} #{p['n']} 어린이놀이시설 #{n}곳의 설치연도, 안전검사 합격 여부와 유효기간, 주소를 확인하세요."
      desc = desc[0, 150]

      # 요약 문단
      ptxt = []
      ptxt << "#{W.josa(p['n'], '은', '는')} #{sido} #{sg} #{dn}#{p['a'].empty? ? '' : "(#{p['a']})"}에 있는 #{p['t']} 내 어린이놀이시설입니다."
      if n == 1
        f = facs.first
        ptxt << "공공데이터에는 놀이시설 1곳이 등록되어 있고, #{W.kym(f['d']) ? "#{W.kym(f['d'])}에 설치된 것으로 기록되어 있습니다" : '설치일은 기록되어 있지 않습니다'}."
      else
        span = first && last ? (first == last ? "모두 #{W.kym(first.strftime('%Y%m%d'))}" : "가장 먼저 설치된 시설은 #{W.kym(first.strftime('%Y%m%d'))}, 가장 최근 시설은 #{W.kym(last.strftime('%Y%m%d'))}") : ''
        ptxt << "공공데이터에는 놀이시설 #{n}곳이 한 장소로 묶여 등록되어 있습니다.#{span.empty? ? '' : " #{span}에 설치된 것으로 기록되어 있습니다."}"
      end
      mgmt = private_n == n ? '민간 관리' : (private_n.zero? ? '공공 관리' : '민간·공공 혼합 관리')
      env = indoor_n == n ? '실내' : (indoor_n.zero? ? '실외' : '실내·실외 혼합')
      ptxt << "#{mgmt} 시설이고 #{env} 놀이터이며, #{rides_n.zero? ? '와우(조합놀이대 등) 타입 놀이기구는 포함되지 않은' : "놀이기구가 포함된 시설이 #{rides_n}곳 있는"} 곳입니다.#{area.positive? ? " 등록된 시설 면적은 합계 약 #{area.round}㎡입니다." : ''}"
      ptxt << (duty_n.zero? ? (facs.any? { |f| f['h'].any? } ? '안전검사 의무 대상은 아닌 것으로 등록되어 있지만, 공공데이터에는 검사를 받은 이력이 있습니다.' : '이 시설은 어린이놀이시설 안전관리법상 안전검사 의무 대상이 아닌 것으로 등록되어 있습니다.') : "안전검사 의무 대상 시설은 #{duty_n}곳이며, 공공데이터에 기록된 최근 검사 기준 #{status_sentence(counts, n)}")

      # 시설 카드
      cards = facs.each_with_index.map do |f, i|
        st = p['_fst'][i]
        hist = f['h'].last(5).reverse
        rows = hist.map do |k, ymd, pass, vld, re|
          v = W.pdate(vld)
          vs = v ? (v < @today ? "#{W.kdate(vld)} <small>(경과)</small>" : W.kdate(vld)) : '-'
          "<tr><td>#{k == 'E1' ? '설치검사' : '정기시설검사'}</td><td>#{W.kdate(ymd)}</td><td>#{pass == 1 ? '합격' : '불합격'}#{re == 1 ? ' (재검사)' : ''}</td><td>#{vs}</td></tr>"
        end.join
        tbl = hist.empty? ? '<p class="pg-legend">공공데이터에 등록된 안전검사 이력이 없습니다.</p>' :
          %(<div class="pg-scroll"><table class="pg-table"><thead><tr><th>검사 종류</th><th>검사일</th><th>판정</th><th>유효기간</th></tr></thead><tbody>#{rows}</tbody></table></div>#{f['h'].size > 5 ? %(<p class="pg-legend">최근 5건만 표시했습니다 (전체 #{f['h'].size}건).</p>) : ''})
        yrs = W.pdate(f['d']) ? "설치 후 #{((@today - W.pdate(f['d'])).to_i / 365.25).floor}년 경과" : ''
        tags = [f['pv'] == 1 ? '민간' : '공공', f['in'] == 1 ? '실내' : '실외', f['du'] == 1 ? '안전검사 의무' : '의무 아님', f['ri'] == 1 ? '놀이기구 포함' : nil].compact.join(' · ')
        %(<div class="pg-fac"><h3>#{W.h(f['n'].empty? ? "놀이시설 #{i + 1}" : f['n'])} #{W.badge(st)}</h3><p class="pg-legend" style="margin:0 0 6px">#{W.h(tags)}#{f['d'].empty? ? '' : " · 설치 #{W.kdate(f['d'])}"}#{yrs.empty? ? '' : " (#{yrs})"}#{f['ar'].to_s.empty? ? '' : " · 면적 #{W.h(f['ar'])}㎡"}</p>#{tbl}</div>)
      end.join

      # 근처 장소
      near = nearby(p, tree)
      near_html = near.empty? ? '' : %(<h2 class="hb-h2">📍 #{W.h(dn)} 근처 다른 놀이터</h2><div class="hub-grid">#{near.map { |q| W.card(q) }.join}</div>)

      # FAQ
      last_rec = facs.flat_map { |f| f['h'] }.max_by { |r| r[1] }
      faq = []
      faq << ["#{W.josa(p['n'], '은', '는')} 안전검사를 받았나요?",
              last_rec ? "공공데이터 기준 가장 최근 검사는 #{W.kdate(last_rec[1])}에 받은 #{last_rec[0] == 'E1' ? '설치검사' : '정기시설검사'}이며 #{last_rec[2] == 1 ? '합격' : '불합격'} 판정입니다. 유효기간은 #{W.kdate(last_rec[3])}까지로 기록되어 있습니다. 시설별 상세 이력은 위 표에서 확인하세요." : "공공데이터에는 이 장소의 안전검사 이력이 등록되어 있지 않습니다.#{duty_n.zero? ? ' 안전검사 의무 대상이 아닌 시설로 등록되어 있습니다.' : ' 의무 대상 시설이라면 관리주체(관리사무소·학교·지자체 등)에 검사 여부를 문의해 보세요.'}"]
      faq << ["#{p['n']}에는 놀이시설이 몇 곳 있고 언제 설치됐나요?",
              first ? "공공데이터에 놀이시설 #{n}곳이 등록되어 있으며, 설치일은 #{first == last ? W.kdate(first.strftime('%Y%m%d')) : "#{W.kdate(first.strftime('%Y%m%d'))}부터 #{W.kdate(last.strftime('%Y%m%d'))}까지"}로 기록되어 있습니다." : "공공데이터에 놀이시설 #{n}곳이 등록되어 있으나 설치일 정보는 없습니다."]
      faq << ['어린이놀이시설 안전검사는 얼마나 자주 받나요?',
              '어린이놀이시설 안전관리법에 따라 설치 후 사용 전에 설치검사를 받고, 이후 2년마다 정기시설검사를 받아야 합니다. 공공데이터의 유효기간도 보통 검사일로부터 2년으로 기록됩니다. 관리주체는 검사 외에도 정기적인 안전점검을 해야 합니다.']

      faq_html = %(<div class="hb-faq">#{faq.map { |q, a| %(<details><summary>#{W.h(q)}</summary><p>#{W.h(a)}</p></details>) }.join}</div>)
      ld_faq = { '@context' => 'https://schema.org', '@type' => 'FAQPage',
                 'mainEntity' => faq.map { |q, a| { '@type' => 'Question', 'name' => q, 'acceptedAnswer' => { '@type' => 'Answer', 'text' => a } } } }
      ld_place = { '@context' => 'https://schema.org', '@type' => 'Playground', 'name' => p['n'],
                   'address' => { '@type' => 'PostalAddress', 'streetAddress' => p['a'], 'addressRegion' => sido, 'addressLocality' => sg, 'addressCountry' => 'KR' } }
      ld_place['geo'] = { '@type' => 'GeoCoordinates', 'latitude' => p['la'], 'longitude' => p['lo'] } if p['la'].to_f.positive?

      map_q = p['a'].empty? ? "#{loc} #{p['n']}" : p['a']
      map_link = p['la'].to_f.positive? ? "https://map.kakao.com/link/map/#{W.enc(p['n'])},#{p['la']},#{p['lo']}" : "https://map.kakao.com/?q=#{W.enc(map_q)}"

      chips = []
      chips << %(<a class="hb-chip" href="#{W.url_region(sido, sg, dn)}">📍 #{W.h(dn)} 놀이터 모아보기</a>) if dn != '기타' && tree[sido][sg][dn].size >= 2
      chips << %(<a class="hb-chip" href="#{W.url_region(sido, sg)}">#{W.h(sg)} 놀이터</a>)
      chips << %(<a class="hb-chip" href="#{W.url_region(sido)}">#{W.h(sido)} 놀이터</a>)

      body = <<~HTML
        <nav class="breadcrumb" aria-label="위치"><a href="/">홈</a><span>›</span><a href="#{W.url_region(sido)}">#{W.h(sido)}</a><span>›</span><a href="#{W.url_region(sido, sg)}">#{W.h(sg)}</a><span>›</span><span>#{W.h(p['n'])}</span></nav>
        <div class="camp-header">
          <div class="camp-tags"><span class="tag tag-safe">📍 #{W.h(loc)}</span><span class="tag tag-type">#{W.h(p['t'])}</span>#{W.badge(p['_st'])}</div>
          <h1 class="camp-title">#{W.h(p['n'])}</h1>
          #{ptxt.map { |t| %(<p class="pg-text">#{W.h(t)}</p>) }.join("\n")}
        </div>
        <div class="hb-chips" style="margin:14px 0">#{chips.join}</div>
        #{ad}
        <div class="camp-section trust-box">
          <h2>🛡️ 안전검사 현황</h2>
          #{W.stat_bar(bucket_counts(p), n)}
          <p class="pg-legend">#{W.legend(bucket_counts(p), n)}</p>
          #{cards}
          <p class="pg-legend" style="margin-top:10px">공공데이터에 등록된 검사 이력 기준이며, 실제 검사 현황과 다를 수 있습니다. 이용 전 현장 안내문(안전검사 합격증명서)을 확인하세요.</p>
        </div>
        <div class="camp-section">
          <h2>📋 기본 정보</h2>
          <dl class="pg-kv">
            <dt>주소</dt><dd>#{W.h(p['a'].empty? ? loc : p['a'])}#{p['z'].empty? ? '' : " (우편번호 #{W.h(p['z'])})"}</dd>
            <dt>설치 장소</dt><dd>#{W.h(p['t'])}</dd>
            <dt>놀이시설 수</dt><dd>#{n}곳</dd>
            <dt>관리 구분</dt><dd>#{mgmt}</dd>
            <dt>실내·실외</dt><dd>#{env}</dd>
            <dt>안전검사 의무</dt><dd>#{duty_n.zero? ? '의무 대상 아님' : "의무 대상 #{duty_n}곳"}</dd>
          </dl>
          <a href="#{W.h(map_link)}" class="reserve-btn secondary" style="margin-top:14px;display:block">🗺️ 카카오맵에서 위치 보기</a>
        </div>
        #{ad}
        #{near_html}
        <h2 class="hb-h2">자주 묻는 질문</h2>
        #{faq_html}
        <script type="application/ld+json">#{JSON.generate(ld_place)}</script>
        <script type="application/ld+json">#{JSON.generate(ld_faq)}</script>
      HTML

      PgPage.new(site, "place/#{p['s']}", { 'title' => title, 'description' => desc, 'og_type' => 'article' }, body)
    end

    def status_sentence(counts, n)
      parts = []
      parts << "검사 유효 #{counts['ok']}곳" if counts['ok'].to_i.positive?
      parts << "유효기간 임박 #{counts['soon']}곳" if counts['soon'].to_i.positive?
      parts << "유효기간 경과 #{counts['expired']}곳" if counts['expired'].to_i.positive?
      parts << "불합격 기록 #{counts['fail']}곳" if counts['fail'].to_i.positive?
      parts << "이용금지 #{counts['ban']}곳" if counts['ban'].to_i.positive?
      parts << "검사 이력 없음 #{counts['none']}곳" if counts['none'].to_i.positive?
      parts << "비대상 #{counts['nd']}곳" if counts['nd'].to_i.positive?
      "놀이시설 #{n}곳 중 #{parts.join(', ')}입니다."
    end

    def bucket_counts(p)
      c = Hash.new(0)
      p['_fst'].each { |s| c[W.bucket(s)] += 1 }
      c
    end

    def nearby(p, tree)
      pool = tree[p['do']][p['sg']].values.flatten.reject { |q| q['s'] == p['s'] }
      same_dn = pool.select { |q| q['dn'] == p['dn'] }
      if p['la'].to_f.positive?
        pt = [p['la'], p['lo']]
        pool = pool.select { |q| q['la'].to_f.positive? }.sort_by { |q| W.km(pt, [q['la'], q['lo']]) }
        res = pool.first(8)
      else
        res = same_dn.first(8)
      end
      res
    end

    # ───────── 허브 공통 ─────────
    def intro_stats(places, label)
      c, fac = W.tally(places)
      yrs = places.flat_map { |p| p['f'].map { |f| f['d'].to_s[0, 4].to_i } }.select { |y| y > 1990 }
      med = yrs.sort[yrs.size / 2]
      lines = []
      lines << "#{label}에는 공공데이터 기준 어린이놀이터 #{W.comma(places.size)}곳(놀이시설 #{W.comma(fac)}곳)이 등록되어 있습니다."
      lines << "이 중 안전검사 유효 시설은 #{W.comma(c['ok'])}곳(#{W.pct(c['ok'], fac)}%), 유효기간이 지났거나 불합격·이용금지로 기록된 시설은 #{W.comma(c['bad'])}곳(#{W.pct(c['bad'], fac)}%)입니다." if fac.positive?
      lines << "놀이시설 설치연도의 중간값은 #{med}년입니다." if med
      [lines, c, fac]
    end

    def type_chips(places)
      cnt = places.map { |p| p['t'] }.tally.sort_by { |k, v| [-v, k] }.first(8)
      cnt.map { |k, v| %(<span class="hub-chip is-plain">#{W.h(k)} #{W.comma(v)}</span>) }.join
    end

    def dong_page(site, sido, sg, dn, list, dongs)
      label = "#{sg} #{dn}"
      lines, c, fac = intro_stats(list, label)
      sorted = list.sort_by { |p| [-p['f'].size, p['n']] }
      neighbors = dongs.keys.reject { |d| d == dn || d == '기타' || dongs[d].size < 2 }.first(14)
      type_txt = list.map { |p| p['t'] }.tally.sort_by { |k, v| [-v, k] }.first(3).map { |k, v| "#{k} #{v}곳" }.join(', ')
      faq = [["#{dn}에는 어린이놀이터가 몇 곳 있나요?", "공공데이터 기준 #{label}에는 놀이터 #{list.size}곳(놀이시설 #{fac}곳)이 등록되어 있습니다. 설치 장소는 #{type_txt} 순으로 많습니다."],
             ["#{dn} 놀이터 안전검사는 믿을 만한가요?", "각 놀이터 페이지에는 공공데이터에 등록된 설치검사·정기시설검사 이력과 유효기간을 그대로 보여줍니다. #{label} 놀이시설 #{fac}곳 중 검사 유효로 기록된 곳은 #{W.pct(c['ok'], fac)}%입니다. 실제 검사 여부는 현장 합격증명서로 확인하세요."]]
      body = <<~HTML
        <nav class="breadcrumb" aria-label="위치"><a href="/">홈</a><span>›</span><a href="#{W.url_region(sido)}">#{W.h(sido)}</a><span>›</span><a href="#{W.url_region(sido, sg)}">#{W.h(sg)}</a><span>›</span><span>#{W.h(dn)}</span></nav>
        <div class="hub-header"><h1>#{W.h(dn)} 놀이터 #{list.size}곳 · #{W.h(sg)} 어린이놀이시설</h1><p>#{W.h(sido)} #{W.h(sg)} #{W.h(dn)} · 안전검사 현황 포함</p></div>
        #{lines.map { |t| %(<p class="hub-lead" style="margin-bottom:6px">#{W.h(t)}</p>) }.join}
        #{W.stat_bar(c, fac)}<p class="pg-legend">#{W.legend(c, fac)}</p>
        #{ad}
        <div class="hub-section"><h2>#{W.h(dn)} 놀이터 목록</h2><div class="hub-grid">#{sorted.map { |p| W.card(p) }.join}</div></div>
        #{neighbors.empty? ? '' : %(<div class="hub-section"><h2>#{W.h(sg)} 다른 동네</h2><div class="hub-chips">#{neighbors.map { |d| %(<a class="hub-chip" href="#{W.url_region(sido, sg, d)}">#{W.h(d)} <em style="font-style:normal;color:#9CA3AF">#{dongs[d].size}</em></a>) }.join}</div></div>)}
        #{ad}
        <h2 class="hb-h2">자주 묻는 질문</h2>
        <div class="hb-faq">#{faq.map { |q, a| %(<details><summary>#{W.h(q)}</summary><p>#{W.h(a)}</p></details>) }.join}</div>
        <p class="hub-note">본 정보는 공공데이터포털(행정안전부) 어린이놀이시설 정보와 안전검사 정보를 기반으로 하며 실제와 다를 수 있습니다.</p>
      HTML
      PgPage.new(site, "region/#{sido}/#{W.slug_path(sg)}/#{dn}",
                 { 'title' => "#{dn} 놀이터 #{list.size}곳 — #{sg} 어린이놀이시설 위치·안전검사",
                   'description' => "#{sido} #{sg} #{dn} 어린이놀이터 #{list.size}곳의 위치와 안전검사 유효 여부, 설치연도를 한눈에 확인하세요."[0, 150] }, body)
    end

    def sg_page(site, sido, sg, dongs)
      list = dongs.values.flatten
      lines, c, fac = intro_stats(list, "#{sido} #{sg}")
      dong_chips = dongs.reject { |d, l| d == '기타' || l.size < 2 }.sort_by { |d, l| [-l.size, d] }
      big = list.sort_by { |p| [-p['f'].size, p['n']] }.first(60)
      rest_n = list.size - big.size
      bad = list.count { |p| %w[fail expired ban].include?(p['_st']) }
      faq = [["#{sg}에는 어린이놀이터가 몇 곳 있나요?", "공공데이터 기준 #{sido} #{sg}에는 놀이터 #{W.comma(list.size)}곳(놀이시설 #{W.comma(fac)}곳)이 등록되어 있습니다. 동네별 목록에서 가까운 놀이터를 찾아보세요."],
             ["#{sg} 놀이터 중 안전검사 유효기간이 지난 곳은?", "공공데이터 기준 #{sg} 놀이터 #{W.comma(list.size)}곳 중 유효기간 경과·불합격·이용금지로 기록된 곳은 #{W.comma(bad)}곳입니다. 개별 장소 페이지에서 시설별 검사 이력을 확인할 수 있습니다."]]
      body = <<~HTML
        <nav class="breadcrumb" aria-label="위치"><a href="/">홈</a><span>›</span><a href="#{W.url_region(sido)}">#{W.h(sido)}</a><span>›</span><span>#{W.h(sg)}</span></nav>
        <div class="hub-header"><h1>#{W.h(sg)} 놀이터 #{W.comma(list.size)}곳 · 어린이놀이시설 안전검사</h1><p>#{W.h(sido)} #{W.h(sg)}</p></div>
        #{lines.map { |t| %(<p class="hub-lead" style="margin-bottom:6px">#{W.h(t)}</p>) }.join}
        #{W.stat_bar(c, fac)}<p class="pg-legend">#{W.legend(c, fac)}</p>
        <p class="pg-legend">설치 장소별: #{type_chips(list)}</p>
        #{ad}
        #{dong_chips.empty? ? '' : %(<div class="hub-section"><h2>#{W.h(sg)} 동네별 놀이터</h2><div class="hub-chips">#{dong_chips.map { |d, l| %(<a class="hub-chip" href="#{W.url_region(sido, sg, d)}">#{W.h(d)} <em style="font-style:normal;color:#9CA3AF">#{l.size}</em></a>) }.join}</div></div>)}
        <div class="hub-section"><h2>#{W.h(sg)} 주요 놀이터#{rest_n.positive? ? " (놀이시설이 많은 순 #{big.size}곳)" : ''}</h2><div class="hub-grid">#{big.map { |p| W.card(p) }.join}</div>#{rest_n.positive? ? %(<p class="hub-note">나머지 #{W.comma(rest_n)}곳은 위 동네별 목록에서 확인할 수 있습니다.</p>) : ''}</div>
        #{ad}
        <h2 class="hb-h2">자주 묻는 질문</h2>
        <div class="hb-faq">#{faq.map { |q, a| %(<details><summary>#{W.h(q)}</summary><p>#{W.h(a)}</p></details>) }.join}</div>
        <p class="hub-note">본 정보는 공공데이터포털(행정안전부) 어린이놀이시설 정보와 안전검사 정보를 기반으로 하며 실제와 다를 수 있습니다.</p>
      HTML
      PgPage.new(site, "region/#{sido}/#{W.slug_path(sg)}",
                 { 'title' => "#{sg} 놀이터 #{W.comma(list.size)}곳 — 어린이놀이시설 위치·안전검사",
                   'description' => "#{sido} #{sg} 어린이놀이터 #{W.comma(list.size)}곳의 위치, 동네별 목록, 안전검사 유효 비율(#{W.pct(c['ok'], fac)}%)을 확인하세요."[0, 150] }, body)
    end

    def sido_page(site, sido, sgs)
      list = sgs.values.flat_map { |d| d.values.flatten }
      lines, c, fac = intro_stats(list, SIDO_FULL_NAME(sido))
      rows = sgs.map do |sg, d|
        l = d.values.flatten
        cc, ff = W.tally(l)
        [sg, l.size, ff, W.pct(cc['ok'], ff), cc['bad']]
      end.sort_by { |r| [-r[1], r[0]] }
      table = rows.map { |sg, n, ff, okp, bad| %(<tr><td><a href="#{W.url_region(sido, sg)}">#{W.h(sg)}</a></td><td>#{W.comma(n)}</td><td>#{W.comma(ff)}</td><td>#{okp}%</td><td>#{W.comma(bad)}</td></tr>) }.join
      faq = [["#{sido}에는 어린이놀이터가 몇 곳 있나요?", "공공데이터 기준 #{SIDO_FULL_NAME(sido)}에는 놀이터 #{W.comma(list.size)}곳(놀이시설 #{W.comma(fac)}곳)이 등록되어 있습니다. 시군구별 표에서 지역을 고르면 동네별 목록으로 이어집니다."]]
      body = <<~HTML
        <nav class="breadcrumb" aria-label="위치"><a href="/">홈</a><span>›</span><span>#{W.h(sido)}</span></nav>
        <div class="hub-header"><h1>#{W.h(SIDO_FULL_NAME(sido))} 놀이터 #{W.comma(list.size)}곳 · 안전검사 현황</h1><p>시군구별 어린이놀이시설 목록</p></div>
        #{lines.map { |t| %(<p class="hub-lead" style="margin-bottom:6px">#{W.h(t)}</p>) }.join}
        #{W.stat_bar(c, fac)}<p class="pg-legend">#{W.legend(c, fac)}</p>
        <p class="pg-legend">설치 장소별: #{type_chips(list)}</p>
        #{ad}
        <div class="hub-section"><h2>#{W.h(sido)} 시군구별 놀이터</h2>
          <div class="pg-scroll"><table class="pg-table"><thead><tr><th>시군구</th><th>놀이터</th><th>놀이시설</th><th>검사 유효</th><th>경과·불합격</th></tr></thead><tbody>#{table}</tbody></table></div></div>
        #{ad}
        <h2 class="hb-h2">자주 묻는 질문</h2>
        <div class="hb-faq">#{faq.map { |q, a| %(<details><summary>#{W.h(q)}</summary><p>#{W.h(a)}</p></details>) }.join}</div>
        <p class="hub-note">본 정보는 공공데이터포털(행정안전부) 어린이놀이시설 정보와 안전검사 정보를 기반으로 하며 실제와 다를 수 있습니다.</p>
      HTML
      PgPage.new(site, "region/#{sido}",
                 { 'title' => "#{SIDO_FULL_NAME(sido)} 놀이터 #{W.comma(list.size)}곳 — 시군구별 어린이놀이시설 안전검사",
                   'description' => "#{SIDO_FULL_NAME(sido)} 어린이놀이터 #{W.comma(list.size)}곳을 시군구별로 찾고 안전검사 유효 비율(#{W.pct(c['ok'], fac)}%)을 확인하세요."[0, 150] }, body)
    end

    def SIDO_FULL_NAME(sido)
      W::SIDO_FULL[sido] || sido
    end

    def safety_page(site, tree)
      rows = W::SIDO_ORDER.select { |s| tree.key?(s) }.map do |sido|
        l = tree[sido].values.flat_map { |d| d.values.flatten }
        c, f = W.tally(l)
        [sido, l.size, f, c['ok'], c['soon'], c['bad'], c['none']]
      end
      tot = rows.each_with_object(Array.new(7, 0)) { |r, a| r[1..].each_with_index { |v, i| a[i + 1] += v } }
      table = rows.map { |s, n, f, ok, soon, bad, none| %(<tr><td><a href="#{W.url_region(s)}">#{W.h(s)}</a></td><td>#{W.comma(n)}</td><td>#{W.comma(f)}</td><td>#{W.pct(ok, f)}%</td><td>#{W.comma(soon)}</td><td>#{W.comma(bad)}</td><td>#{W.comma(none)}</td></tr>) }.join
      body = <<~HTML
        <nav class="breadcrumb" aria-label="위치"><a href="/">홈</a><span>›</span><span>안전검사 현황</span></nav>
        <div class="hub-header"><h1>전국 어린이놀이시설 안전검사 현황</h1><p>시도별 검사 유효·경과 비율 (공공데이터 기준 #{@today.strftime('%Y년 %-m월 %-d일')})</p></div>
        <p class="hub-lead">공공데이터에 등록된 전국 어린이놀이터 #{W.comma(tot[1])}곳, 놀이시설 #{W.comma(tot[2])}곳의 설치검사·정기시설검사 이력을 시도별로 집계했습니다. 검사 유효 시설은 #{W.pct(tot[3], tot[2])}%, 유효기간이 지났거나 불합격·이용금지로 기록된 시설은 #{W.pct(tot[5], tot[2])}%입니다.</p>
        #{ad}
        <div class="pg-scroll"><table class="pg-table"><thead><tr><th>시도</th><th>놀이터</th><th>놀이시설</th><th>검사 유효</th><th>임박(60일 이내)</th><th>경과·불합격·이용금지</th><th>이력 없음·비대상</th></tr></thead><tbody>#{table}</tbody></table></div>
        <div class="hb-box"><h2>안전검사는 이렇게 진행됩니다</h2>
          <p>어린이놀이시설 안전관리법에 따라 관리주체는 놀이시설을 설치한 뒤 사용하기 전에 설치검사를 받고, 이후 2년마다 정기시설검사를 받아야 합니다. 검사에 합격하면 유효기간(보통 2년)이 부여되고, 불합격하면 보수 후 재검사를 받습니다. 이 사이트는 공공데이터에 등록된 검사 이력과 유효기간을 그대로 보여주며, 유효기간이 지났다는 기록이 곧바로 위험을 뜻하지는 않습니다. 이후 검사가 아직 공공데이터에 반영되지 않았을 수 있기 때문입니다.</p></div>
        #{ad}
        <p class="hub-note">집계 기준: 폐쇄된 시설은 제외했고, 안전검사 의무 대상이 아닌 시설과 이력이 없는 시설은 마지막 열에 합쳐 표시했습니다.</p>
      HTML
      PgPage.new(site, 'safety', { 'title' => '전국 어린이놀이시설 안전검사 현황 — 시도별 유효·경과 비율',
                                   'description' => "전국 어린이놀이터 #{W.comma(tot[1])}곳의 안전검사 유효 비율과 시도별 현황을 공공데이터로 집계했습니다."[0, 150] }, body)
    end

    def home_stats_page(site)
      c = @all.flat_map { |p| p['_fst'] }.tally
      total_fac = @all.sum { |p| p['f'].size }
      json = JSON.generate({ 'places' => @all.size, 'facilities' => total_fac, 'ok' => W.pct(c['ok'].to_i, total_fac),
                             'sidos' => @tree.map { |k, v| [k, v.values.flat_map { |d| d.values.flatten }.size] }.to_h })
      PgJson.new(site, '', 'stats.json', json)
    end

    def write_search_index(site, tree)
      arr = []
      W::SIDO_ORDER.each do |sido|
        next unless tree.key?(sido)

        tree[sido].each { |sg, dongs| dongs.each { |dn, l| l.each { |p| arr << [p['n'], p['s'], sido, sg, dn, p['t'], p['f'].size] } } }
      end
      site.pages << PgJson.new(site, '', 'search_index.json', JSON.generate(arr))
    end
  end
end
