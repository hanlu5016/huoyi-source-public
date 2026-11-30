try:
    from base.spider import BaseSpider
except Exception:
    try:
        from base import BaseSpider
    except Exception:
        class BaseSpider:
            pass


import base64
import gzip
import hashlib
import html as _html
import re
import time
import urllib.parse
import urllib.request


BASE = 'https://1wk.top'
UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'
PAGE_SIZE = 24
YEARS = [str(y) for y in range(2027, 2006, -1)]
OTHER_LABELS = ['磁力', '無碼流出', '高清', '字幕']

CODED_T1 = ['童貞', 'NTR', '猎艳', '淫乱', '屈辱', '痴女', '羞耻', '通奸', '出道作品', '淫语', '恋乳', '戏剧', '偶像', '主観', '纪录片', '感谢粉丝', '游泳比赛', '最佳女优', '角色扮演', '年轻的妻子', '温泉', '美观', '后宫', '校园事情', '未亡人', '偷窥', '妄想', '恋爱', '原创合作', '恋腿', '其他癖好', '约会', '女同性恋', '晒黑', '幻想', '运动', '迷你系', '多章故事', '旅行', '傲娇', '模型', '女同性恋之吻', '黑人男优', '胸走光', '恶作剧', '酒店', '酒会', '赛车模特', '处女', '新人陆续登场', '白人女优', '恐怖', '动画片', '企划', '性爱', '伴侣', '动作', '合作作品', '特效', '暗黑系', '医院', '投稿', '西洋', '玩偶', '女性向', '復刻', '笑料', '愛情喜劇', '面试', '母亲之友', '惊悚片', '经典作品', '妄想族', '艾曼纽', '極道']
CODED_T2 = ['数码摩', '按摩棒', '潮吹', '3P・4P', '骑乘位', '极致高潮', '香汗淋漓', '恋臀', '白目・失神', '乱伦', '肥皂', 'M男', '乳液', '拘束', '监禁', '男潮吹', 'SM', '玩具', '鬼畜', '按摩', '户外露出', '肛门', '顔面騎乗', 'M女', '洗澡', '束缚', '夫妻交换', '瑜伽', '猫耳', '车震', '两女', '时间停止', '性玩具', '异物插入', '假阳具', '神之手', '蜡烛', '粪便', '触手', '电动跳蚤', '体验告白', '同性恋', '变身']
CODED_T3 = ['大屁股', '苗条', '巨乳', '熟女', '美乳', '身高', '貧乳', '白虎', '巨根', '超乳', '肉感', '母乳', '长得像', '软体', '鼻钩']
CODED_T4 = ['素人', '美少女', '教師', '女学生', '姐姐', '妓女', '人妻', '水手服', '大学生', '辣妹', '婊子', '上司', '同事', '捜査官', '护士', '小姐', '姐妹', '青梅竹马', '女佣', '岳母', '母亲', '孕妇', '秘书', '医生', '接待员', '兔女郎', '夫妻', '家庭教师', '翔田', '运动员', '乘务员', '播音员', '女格斗家', '小只马', '新娘', '叔伯母', '社团经理', '女房东', '肌肉女', '明星', '服务员', '巴士导游', '迷你裙警察', '讲师', '养女', '人妖', '女竞选人', '变性', '女战士', '宅男', '女忍市', '巫女', '祖父', '啦啦队长', '亚洲女星', '公主', '奶奶', '女王', '魔法少女']
CODED_T5 = ['口交', '亲吻', '中出', '乳交', '舔阴', '打手枪', '颜射', '小便', '深喉咙', '吞咽', '乱交', '足交', '肛交', '自慰', '喝尿', '打屁股', '早泄', '虐待', '拷问', '捆绑', '舞蹈', '搔痒', '灌肠', '拳交', '排便', '呕吐物', '面具', '怀孕', '食粪']
CODED_T6 = ['连裤袜', '薄码', 'OL', '制服', '浴衣', '内衣', '色情穿着', '眼镜', '校服', '运动裤', '职业装', '连体衣', '没穿胸罩', '泳装', '迷你裙', '过膝袜', '裸体围裙', '没穿内裤', '中国服饰', '紧身衣', '女装', '宽松袜子']
CODED_T7 = ['高清画质', '4K', '单体作品', '高清VR', '奇闻趣事', 'VR専用', '最佳集合', 'Onasapo', '4時間以上作品', '各种职业', '三上悠亜キャンペーン30％OFF第1弾', '局部特写', '16時間以上作品', '8KVR', 'How To', '3D', 'SF', '游戏实况', '六点九', '其他', '图片视频', '套装产品', '放置', '妄想族2022年下半期ヒットTOP100', '妄想族2021年上半期ヒットTOP100', 'V影院', 'BL', '三上悠亜キャンペーン30％OFF第2弾', '日替わりセール◆', 'R-18', '独立制作人', '大共演フェスティバル20％OFF第1弾', '妄想族30％OFF第1弾', '男子が好きな撮影場所ランキング30％OFF第2弾', '妄想族30％OFF第2弾', '人妻作品お気に入り上位30％OFF第1弾', '春のパンツまつり30％OFF第1弾', '台湾モデル', '50％OFFキャンペーン第7弾', '50％OFFキャンペーン第8弾', '50％OFFキャンペーン第9弾', '50％OFFキャンペーン第10弾', '単体作品', '手コキ', '女子校生', 'ドラマ', '独占配信', 'ハイビジョン', 'フェラ', 'コスプレ', '女優ベスト・総集編', '顔射']
WESTERN_TAGS = ['口交', '棕髮', '白种人', 'Deepthroat', 'Desk', '脚', '面部', 'long', '高跟鞋', 'Indoor', 'bathroom', 'LongHair', 'shaved', '传教士', 'Ass', '天然胸', 'Pussy', 'Schoolgirl', 'props', 'Skirts']
DOMESTIC_TAGS = ['巨乳', '蘿莉', '美腿', '美尻', '癡漢', '癡女', '華人', 'MDL麻豆電影AV', '麻豆傳媒', '熟女', '長髮', 'NTR', '職業', 'MAN女性向', '短髮', '貧乳', 'MAD單元劇', 'MAD情慾國潮', '職場OL', '人妻']

SECTIONS = {
    'coded': ('有码', '/default.cpp', '/search.php', '/c/'),
    'western': ('欧美', '/western.java', '/western_search.java', '/c4/'),
    'domestic': ('国产', '/domestic_index.js', '/domestic_search.php', '/c3/'),
}
SECTION_YEARS = {
    'western': [str(y) for y in range(2026, 2016, -1)],
    'domestic': [str(y) for y in range(2026, 2020, -1)],
}


def _md5(text):
    return hashlib.md5(text.encode('utf-8')).hexdigest()


def _fetch(url, timeout=45):
    last = None
    for _ in range(3):
        try:
            req = urllib.request.Request(url, headers={
                'User-Agent': UA,
                'Referer': BASE + '/',
                'Accept-Encoding': 'gzip',
            })
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                data = resp.read()
                if resp.headers.get('Content-Encoding') == 'gzip':
                    data = gzip.decompress(data)
            text = data.decode('utf-8', 'replace')
            if text:
                return text
        except Exception as exc:
            last = exc
            time.sleep(1.5)
    if last is not None:
        raise last
    return ''


def _decode(text):
    out = [text or '']
    for block in re.findall(r'atob\("([A-Za-z0-9+/=]+)"\)', text or ''):
        try:
            out.append(base64.b64decode(block).decode('utf-8', 'replace'))
        except Exception:
            pass
    return '\n'.join(out)


def _strip(fragment):
    text = re.sub(r'<[^>]+>', '', fragment or '')
    return _html.unescape(text).strip()


def _code_key(code):
    s = (code or '').upper().replace(' ', '')
    m = re.match(r'^\d{2,4}([A-Z][A-Z0-9]*-?\d+)$', s)
    if m:
        s = m.group(1)
    m = re.match(r'^([A-Z]+)-?0*(\d+)$', s)
    if m:
        s = m.group(1) + '-' + (m.group(2) or '0')
    return s


def _is_date(text):
    return re.match(r'^\d{4}-\d{2}-\d{2}$', text or '') is not None


def _is_code_like(text):
    return re.match(r'^[A-Za-z][A-Za-z0-9]*-\d+$', text or '') is not None


def _cards(text, tid):
    prefix = SECTIONS[tid][3]
    items = []
    for block in re.split(r'class="post grid', text or '')[1:]:
        m = re.search(r'href="(' + re.escape(prefix) + r'[^"]+)"', block)
        if not m:
            continue
        path = m.group(1)
        tm = re.search(r'<h3[^>]*>\s*<a[^>]*>(.*?)</a>', block, re.S)
        name = _strip(tm.group(1)) if tm else ''
        im = re.search(r'data-src="([^"]+)"', block)
        if not im:
            im = re.search(r'<img[^>]+src="([^"]+)"', block)
        pic = im.group(1) if im else ''
        if pic.endswith('/themes/thumbnail.png') or pic.endswith('.svg'):
            pic = ''
        spans = [_strip(s) for s in re.findall(r'<span class="time">(.*?)</span>', block, re.S)]
        spans = [s for s in spans if s]
        if tid == 'coded':
            code = ''
            for span in spans:
                if _is_code_like(span):
                    code = span
            if not code:
                continue
            remarks = next((s for s in spans if _is_date(s)), '')
            items.append({
                'vod_id': code,
                'vod_name': name,
                'vod_pic': pic,
                'vod_remarks': remarks,
                '_path': path,
            })
        else:
            remarks = next((s for s in spans if _is_date(s)), '')
            items.append({
                'vod_id': path,
                'vod_name': name,
                'vod_pic': pic,
                'vod_remarks': remarks,
                '_path': path,
            })
    return items


def _public(items):
    return [{k: v for k, v in item.items() if not k.startswith('_')}
            for item in items]


def _pagecount(text, pg, count):
    m = re.search(r'最大页\s*(\d+)', text or '')
    if m:
        try:
            return int(m.group(1))
        except Exception:
            pass
    return pg + 1 if count >= PAGE_SIZE else pg


def _filter_entry(key, name, labels):
    values = [{'n': '全部', 'v': ''}]
    for label in labels:
        values.append({'n': label, 'v': label})
    return {'key': key, 'name': name, 'value': values}


def _build_filters():
    coded = [_filter_entry('year', '年份', YEARS),
             _filter_entry('other', '资源', OTHER_LABELS)]
    for key, name, labels in (
            ('t1', '主题', CODED_T1), ('t2', '玩法', CODED_T2),
            ('t3', '体型', CODED_T3), ('t4', '角色', CODED_T4),
            ('t5', '行为', CODED_T5), ('t6', '服装', CODED_T6),
            ('t7', '规格', CODED_T7)):
        coded.append(_filter_entry(key, name, labels))
    western = [_filter_entry('year', '年份', SECTION_YEARS['western']),
               _filter_entry('tag', '标签', WESTERN_TAGS)]
    domestic = [_filter_entry('year', '年份', SECTION_YEARS['domestic']),
                _filter_entry('tag', '标签', DOMESTIC_TAGS)]
    return {'coded': coded, 'western': western, 'domestic': domestic}


def _category_url(tid, pg, extend):
    extend = extend or {}
    if tid == 'coded':
        params = []
        year = (extend.get('year') or '').strip()
        if year:
            params.append('year=' + _md5(year))
        params.append('Ttype=1')
        other = (extend.get('other') or '').strip()
        params.append('other=' + (_md5(other) if other else 'all'))
        for key in ('t1', 't2', 't3', 't4', 't5', 't6', 't7'):
            value = (extend.get(key) or '').strip()
            params.append(key + '=' + (_md5(value) if value else ''))
        params.append('page=' + str(pg))
        return BASE + '/default.cpp?' + '&'.join(params)
    years = SECTION_YEARS[tid]
    year = (extend.get('year') or '').strip() or years[0]
    tag = (extend.get('tag') or '').strip()
    params = ['year=' + _md5(year),
              'tag=' + (_md5(tag) if tag else 'all'),
              'other=all', 'ytype=1', 'sort=DESC', 'page=' + str(pg)]
    return BASE + SECTIONS[tid][1] + '?' + '&'.join(params)


def _search_token(tid):
    page = _decode(_fetch(BASE + SECTIONS[tid][2]))
    code = re.search(r'name="code"\s+value="(\d+)"', page)
    hashed = re.search(r'name="hash"\s+value="([0-9a-fA-F]+)"', page)
    if not code or not hashed:
        return None
    return code.group(1), hashed.group(1)


def _search_cards(tid, keyword):
    token = _search_token(tid)
    if token is None:
        return []
    url = (BASE + SECTIONS[tid][2] + '?s=' +
           urllib.parse.quote(str(keyword)) +
           '&code=' + token[0] + '&hash=' + token[1])
    return _cards(_decode(_fetch(url)), tid)


def _stills(text):
    marker = text.find('id="hiddenButton"')
    if marker < 0:
        return []
    open_idx = text.rfind('<div', 0, marker)
    if open_idx < 0:
        return []
    depth = 0
    end = len(text)
    for tag in re.finditer(r'<div\b|</div>', text[open_idx:]):
        if tag.group(0).startswith('</'):
            depth -= 1
            if depth == 0:
                end = open_idx + tag.end()
                break
        else:
            depth += 1
    scope = text[open_idx:end]
    stills = []
    seen = set()
    for url in re.findall(r'<a href="(https?://[^"]+?\.(?:jpg|jpeg|png))"', scope):
        if url not in seen:
            seen.add(url)
            stills.append(url)
    if not stills:
        for url in re.findall(r'data-src="(https?://[^"]+?\.(?:jpg|jpeg|png))"', scope):
            if url not in seen:
                seen.add(url)
                stills.append(url)
    return stills


_META_LABELS = ('番號', '发布时间', '時長', '导演', '片商', '系列', '類別', '演員', '男优')


def _parse_detail(vid, text):
    title_m = re.search(r'MyAv番号查询--\[([^\]]*)\]([^\n<]*)', text)
    head = title_m.group(1).strip() if title_m else ''
    name = _strip(title_m.group(2)) if title_m else ''
    if not name:
        name = head
    meta = {}
    intro = ''
    for cell in re.findall(r'<td[^>]*>([\s\S]*?)</td>', text):
        cell_text = _strip(cell)
        if not cell_text:
            continue
        matched = False
        for label in _META_LABELS:
            if cell_text.startswith(label + ':') or cell_text.startswith(label + '：'):
                meta[label] = cell_text[len(label) + 1:].strip()
                matched = True
                break
        if matched:
            continue
        if cell_text.startswith('[') or cell_text in ('标签', '磁力地址', '复制'):
            continue
        if len(cell_text) > len(intro):
            intro = cell_text
    tags = []
    tag_m = re.search(r'TAG:\s*((?:<a[^>]*>[^<]*</a>\s*,?\s*)+)', text)
    if tag_m:
        tags = [_strip(t) for t in re.findall(r'>([^<]*)</a>', tag_m.group(1))]
        tags = [t for t in tags if t]
    sample = re.search(r'initFluidPlayer\(\s*"[^"]*",\s*"([^"]+)"(?:\s*,\s*"([^"]*)")?', text)
    mp4 = sample.group(1) if sample else ''
    poster = sample.group(2) if sample and sample.group(2) else ''
    cover = poster
    if not cover:
        og = re.search(r'property="og:image"\s+content="([^"]+)"', text)
        if og:
            cover = og.group(1)
    actors = [a for a in (meta.get('演員', ''), meta.get('男优', '')) if a]
    pubdate = meta.get('发布时间', '')
    vod = {
        'vod_id': vid,
        'vod_name': name,
        'vod_pic': cover,
        'vod_content': intro,
        'vod_actor': ', '.join(actors),
        'vod_director': meta.get('导演', ''),
        'vod_pubdate': pubdate,
        'vod_year': pubdate[:4] if len(pubdate) >= 4 else '',
        'vod_duration': meta.get('時長', ''),
        'vod_class': meta.get('類別', ''),
        'vod_tag': ', '.join(tags),
        'stills': _stills(text),
    }
    extra = []
    if meta.get('番號'):
        extra.append('番号 ' + meta['番號'])
    if meta.get('片商'):
        extra.append('片商 ' + meta['片商'])
    if meta.get('系列'):
        extra.append('系列 ' + meta['系列'])
    if extra:
        vod['vod_remarks'] = ' · '.join(extra)
    if mp4:
        vod['vod_play_from'] = '1wk预览'
        vod['vod_play_url'] = '预览$' + mp4
    return vod


def _norm_pg(pg):
    try:
        return int(pg)
    except Exception:
        try:
            return int(str(pg).strip())
        except Exception:
            return 1


def _norm_id(ids):
    if isinstance(ids, (list, tuple)):
        return str(ids[0]) if ids else ''
    return str(ids or '')


class Spider(BaseSpider):
    def getName(self):
        return '1wk'

    def getDependence(self):
        return []

    def init(self, extend=''):
        pass

    def destroy(self):
        pass

    def homeContent(self, filter=''):
        classes = [{'type_id': tid, 'type_name': SECTIONS[tid][0]}
                   for tid in ('coded', 'western', 'domestic')]
        items = []
        try:
            items = _cards(_decode(_fetch(BASE + '/default.cpp?page=1')), 'coded')
        except Exception:
            items = []
        return {'class': classes, 'list': _public(items), 'filters': _build_filters()}

    def homeVideoContent(self):
        try:
            items = _cards(_decode(_fetch(BASE + '/default.cpp?page=1')), 'coded')
        except Exception:
            items = []
        return {'list': _public(items)}

    def categoryContent(self, tid, pg, filter=False, extend=None):
        tid = str(tid or 'coded')
        if tid not in SECTIONS:
            tid = 'coded'
        pg = _norm_pg(pg)
        text = _decode(_fetch(_category_url(tid, pg, extend or {})))
        items = _cards(text, tid)
        return {'list': _public(items), 'page': pg,
                'pagecount': _pagecount(text, pg, len(items)),
                'limit': len(items), 'total': pg * PAGE_SIZE}

    def detailContent(self, ids):
        vid = _norm_id(ids).strip()
        if not vid:
            return {'list': []}
        if vid.startswith('/c'):
            text = _decode(_fetch(BASE + vid))
            return {'list': [_parse_detail(vid, text)]}
        hits = _search_cards('coded', vid)
        path = ''
        for hit in hits:
            if _code_key(hit['vod_id']) == _code_key(vid):
                path = hit.get('_path', '')
                break
        if not path:
            return {'list': []}
        text = _decode(_fetch(BASE + path))
        return {'list': [_parse_detail(vid, text)]}

    def searchContent(self, key, quick=False, pg=1):
        pg = _norm_pg(pg)
        if pg > 1:
            return {'list': [], 'page': pg, 'pagecount': 1, 'limit': 0, 'total': 0}
        items = []
        for tid in ('coded', 'western', 'domestic'):
            try:
                items.extend(_search_cards(tid, key))
            except Exception:
                pass
        return {'list': _public(items), 'page': 1, 'pagecount': 1,
                'limit': len(items), 'total': len(items)}

    def playerContent(self, flag, id, vipFlags=None):
        url = _norm_id(id)
        if '$' in url:
            url = url.split('$', 1)[1]
        return {'parse': 0, 'playUrl': url, 'url': url,
                'header': {'User-Agent': UA, 'Referer': BASE + '/'}}

    def localProxy(self, param=None):
        return [404, 'text/plain', b'', {}]

    def isVideoFormat(self, url):
        return str(url or '').split('?')[0].endswith(('.mp4', '.m3u8'))

    def manualVideoCheck(self):
        return True

    def action(self, action, params=None):
        return {'code': 0, 'msg': 'ok'}
