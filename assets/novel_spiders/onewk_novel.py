import base64
import gzip
import hashlib
import html as _html
import json
import re
import time
import urllib.parse
import urllib.request

try:
    from base.spider import BaseSpider
except Exception:
    try:
        from base import BaseSpider
    except Exception:
        class BaseSpider:
            pass


BASE = 'https://www.n09.cmt5.top'
OTHER = 'bf5b2f646a46bb4e4d1474d4f8910032'
UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'

TAGS = ['乱伦文学', '强暴虐待', '都市激情', '人妻交换', '家庭乱伦', '人妻熟女', '学生校园', '武侠科幻', '校园春色', '名人明星', '都市生活', '人妻文学', '另类小说', '另类文学', '动漫改编', '性知识', '另类其它', '经验故事', '学园文学', '变身系列', '乱伦文章', '异国文学', '武侠文学', '3P文学', '短篇文学', '未分类文章', '制服文学', '正妹文学']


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


def _articles(text):
    items = []
    seen = set()
    for block in re.split(r'class="post grid', text or '')[1:]:
        m = re.search(r'href="(/article\.php\?id=[^"]+)"', block)
        if not m:
            continue
        path = m.group(1)
        if path in seen:
            continue
        a_start = block.rfind('<a', 0, m.start())
        if a_start < 0:
            continue
        i = a_start
        in_quote = False
        while i < len(block):
            ch = block[i]
            if ch == '"':
                in_quote = not in_quote
            elif ch == '>' and not in_quote:
                break
            i += 1
        close = block.find('</a>', i)
        if close < 0:
            continue
        title = _strip(block[i + 1:close])
        if not title:
            continue
        seen.add(path)
        items.append({'vod_id': path, 'vod_name': title, 'vod_pic': '', 'vod_remarks': ''})
    return items


def _pagecount(text, pg, count):
    m = re.search(r'最大页\s*(\d+)', text or '')
    if m:
        try:
            return int(m.group(1))
        except Exception:
            pass
    return pg + 1 if count >= 24 else pg


def _list_url(tag_label, pg):
    tag = _md5(tag_label) if tag_label else 'all'
    return (BASE + '/index.php?tag=' + tag + '&other=' + OTHER +
            '&ytype=1&Ttype=1&sort=DESC&page=' + str(pg))


_TEXT_STOP_LINES = ('友情連結', '友情链接', '广告合作联系', '最新评论', '发表评论')
_TEXT_CHROME_LINES = ('标签分类', '其它分区▼', '视频分区', '漫画分区', '韩国漫画',
                      'BT种子分区', '小说查询', '成人小说数据库', '点击获取')


def _is_chrome(line, title):
    if line in _TEXT_CHROME_LINES:
        return True
    if line.startswith(('小说内容', '友情連結', '友情链接', '@20', '色情小说',
                        '18-U.S.C', '最新地址')):
        return True
    if '成人小说数据库--' in line:
        return True
    if title and line == title:
        return True
    return False


def _article_text(text, title=''):
    text = re.sub(r'<script[\s\S]*?</script>', '', text or '')
    text = re.sub(r'<style[\s\S]*?</style>', '', text)
    marker = text.find('article-content')
    if marker < 0:
        return ''
    start = text.find('小说内容', marker)
    if start < 0:
        start = marker
    body = text[start:]
    social = body.find('article-social')
    if social > 0:
        body = body[:social]
    body = re.sub(r'<br\s*/?>', '\n', body)
    body = re.sub(r'</p>', '\n', body)
    body = re.sub(r'</tr>', '\n', body)
    plain = _html.unescape(re.sub(r'<[^>]+>', '', body))
    lines = []
    started = False
    for line in plain.split('\n'):
        line = line.strip()
        if not line:
            continue
        if re.match(r'^~{3,}$', line):
            break
        if started and line.startswith(_TEXT_STOP_LINES):
            break
        if not started and _is_chrome(line, title):
            continue
        started = True
        lines.append(line)
    return '\n'.join(lines)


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
        return '🔞1wk小说'

    def getDependence(self):
        return []

    def init(self, extend=None):
        pass

    def destroy(self):
        pass

    def homeContent(self, filter=False):
        classes = [{'type_id': 'all', 'type_name': '全部'}]
        for tag in TAGS:
            classes.append({'type_id': tag, 'type_name': tag})
        items = []
        try:
            items = _articles(_decode(_fetch(_list_url('', 1))))
        except Exception:
            items = []
        return {'class': classes, 'list': items, 'filters': {}}

    def homeVideoContent(self):
        try:
            items = _articles(_decode(_fetch(_list_url('', 1))))
        except Exception:
            items = []
        return {'list': items}

    def categoryContent(self, tid, pg, filter=False, extend=None):
        tid = _norm_id(tid)
        pg = _norm_pg(pg)
        label = '' if tid in ('', 'all') else tid
        text = _decode(_fetch(_list_url(label, pg)))
        items = _articles(text)
        return {'list': items, 'page': pg,
                'pagecount': _pagecount(text, pg, len(items)),
                'limit': len(items), 'total': pg * 24}

    def detailContent(self, ids):
        vid = _norm_id(ids).strip()
        if not vid.startswith('/article.php'):
            return {'list': []}
        text = _decode(_fetch(BASE + vid))
        title_m = re.search(r'成人小说数据库--([^\n<]+)', text)
        name = _strip(title_m.group(1)) if title_m else vid
        content = _article_text(text, name)
        if not content:
            return {'list': []}
        payload = json.dumps({'title': name, 'content': content}, ensure_ascii=False)
        return {'list': [{
            'vod_id': vid,
            'vod_name': name,
            'vod_pic': '',
            'vod_actor': '',
            'vod_remarks': '短篇小说',
            'vod_content': content[:300],
            'vod_tag': 'text',
            'vod_player': '书',
            'vod_play_from': '小说',
            'vod_play_url': '正文$novel://' + payload,
        }]}

    def searchContent(self, key, quick=False, pg=1):
        pg = _norm_pg(pg)
        page = _decode(_fetch(BASE + '/search.php'))
        code = re.search(r'name="code"\s+value="(\d+)"', page)
        hashed = re.search(r'name="hash"\s+value="([0-9a-fA-F]+)"', page)
        if not code or not hashed:
            return {'list': [], 'page': pg, 'pagecount': 1, 'limit': 0, 'total': 0}
        url = (BASE + '/search.php?s=' + urllib.parse.quote(str(key)) +
               '&code=' + code.group(1) + '&hash=' + hashed.group(1))
        text = _decode(_fetch(url))
        if pg > 1:
            st = re.search(r'SearchType=([^&"]+)', text)
            if not st:
                return {'list': [], 'page': pg, 'pagecount': pg, 'limit': 0, 'total': 0}
            url = (BASE + '/search.php?s=' + urllib.parse.quote(str(key)) +
                   '&SearchType=' + st.group(1) +
                   '&code=' + code.group(1) + '&hash=' + hashed.group(1) +
                   '&page=' + str(pg))
            text = _decode(_fetch(url))
        items = _articles(text)
        return {'list': items, 'page': pg,
                'pagecount': _pagecount(text, pg, len(items)),
                'limit': len(items), 'total': len(items)}

    def playerContent(self, flag, id, vipFlags=None):
        raw = str(id or '')
        url = raw
        if '$' in raw:
            url = raw.split('$', 1)[1]
        if url.startswith('novel://'):
            return {'parse': 0, 'playUrl': url, 'url': url, 'header': {}, 'vod_player': '书'}
        return {'parse': 0, 'playUrl': url, 'url': url, 'header': {}}

    def localProxy(self, param):
        return [404, 'text/plain', b'', {}]

    def isVideoFormat(self, url):
        return False

    def manualVideoCheck(self):
        return True

    def action(self, action, params=None):
        return {'code': 0, 'msg': 'ok'}
