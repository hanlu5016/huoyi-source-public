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
import re
import time
import urllib.parse
import urllib.request


UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36'
GATE_NO = '02'
FALLBACK_SUFFIX = 'm02.mp23.top'
PREFIX = 'owc'
TAGS = [('W1mpeGk36Y6VZcKAucEN65bsujFcfFbc_m6m2WFjE30LyuiTCvQagfbX86TpE3FDVEd6jXbB3Sf_jlXpWa2pzg==', '高潮'), ('gjIyb7R78QN0JRx3lM2cMgnGS8xETWgzHYhzcKrBvQFK46QYFsGsz8vziwA2iGxnDghN0aCfW1Qs3rUt4qK_aw==', '巨乳'), ('9RragTQ5VJulOy9BePjU63esKtLXSWxJJDTCOUpaF_B5zwoDndL8rgHHtdnUE8QUTilgDOxpU-vdBhwJUgMKbw==', '熟女'), ('ZydqyNGgCC3Ul6kNynidnFTtz8G8empeVdaXCoNPcStW1M4Cc0KAh1OojQX8-EoQaXigTMvAk5hqjnMj-ynDCQ==', '中出'), ('6hCe-EOy9f2Sw1VrVeRQPH8ONI-wbN_GIqzMPP4fJ3Fuaio4vP1KYdzgLai_36cqyS0x4JQL4IV2RApDJrM53A==', 'NTR'), ('LlU5GF0zXV1XkpYgpsHyyuMn2yVz3mLLckWxEPcbX8B1BpUu1oLiLTDcJwucuG7qwdVx9d_bXGEfJ2n_XVGTQA==', '马尾辫'), ('jpT6o9_Z3j7xHN-RWsmySh3PKhtfM6Uy2ZrMZYjxJ2x8658HeboBrC0mYY1m7a1LfDiG8bRAcwEG22J0-C5X3w==', '多人运动'), ('hEQSVn5StZRjpwEDezpUE9BmU6YOpjHobQdiBlh_LvgfhIv3m0HqxPG4CcrQ9jOxt5gV-OtyOYBiE3WfqJsfOA==', '童真'), ('vYIS7ShkN0I2VOHEoWdyuhAdTDC_TIobsDA-LFdb_ddOMMUHEsSFqHd20v7NIn-MvxtxwTQD8fVIO6glKMttSQ==', '大屁股'), ('LgU-lnNlAWXznY-fZ_mdmEbNgtBvg37b0sKyf4Q2fYDvF2CnKXQJCGGTCz9yZI3_zc4FkHhZa3IvwG9_-hi9Og==', '丝袜'), ('AXDmsqPhcRfiLmClFVh1N-1d9wVhhEVAlsJNdMQErJzomQzjGeH1Jrfkl9vd-O455by-oCAMmcPGQk7Cmiq-lg==', '猫女'), ('s1aWSQvwcBNpj9ihxsKaAsCs5bx__emH2Iaq9pNxmNhok0HOfj2tC9XSmaz69q7LFG0XLU5G1BuHRQ8W_Gy9jQ==', '母亲'), ('7Mn70Vpf0eC6duIcbeIJE8DwOLjgN8oLUZ4Lmu6wSbdZjWrWtZNqGxXm83nDKQuDcLXXf_e6tPQoBlCnvaWyBg==', '2026'), ('So3bxZbE5EWsWxx9_YB1NpNEBWXpf74yklKFeZkd1UFnuBAeDJWR2vuluXwNbWPE00k-TQafaBzNU4xNW_72QA==', '2025'), ('gJumhF7V1f_60Pl3COOnr8KFlgF7tQZWGMrzozxzETaDifFShPuFVBF_BLNhNddhOMlO7USg0mxyAFI4yJ1q4A==', '2024'), ('qJhbXWm0DTTcf0-cyIv_Mkpa1Xh70pxWRhvI57jJAi7KM9UDra0JmhP45c5lv1K386t_xBoI1WCTcSenVC__Jg==', '2023'), ('arZ6w_xxyQcXlmA1hDgNliJeMET1SZlSFmSGdMei45CR1dPpSsyn8TEC-p2tEDczeaOAsiL-_aHY4m6Cj-PXGg==', '2014'), ('SKRJtXAOFpJLCpT23cATB_ENX4kVICluAdjG-ZY8RCp_SMuVXvw3ZVhjlVnc0N00Drdsrvsw50pnkL67FcgDyA==', '2013'), ('ZiKgZPgCmfKRU97gyo-yCTKPMlYTA-j1VBE-PmqLFHYmE_jjqekokSwYfV1RaX_yTd7ZziMuLRoNPhbCVNd2ig==', '2012'), ('2aJKjheqiAjfEvqX73dvB9_SvAzmxS5AYcvd9z2zYDFabRBV-m3m4WeXOWSWdM_aYw6EQXCpN7SJ-dbWdCkxgQ==', '2011'), ('LIADH6GDK63Xrl-qgm7W-a7MsDM8mSNCUABX4XEs8OwDAAi88lNM8D4isXUSF91S-7RAA8SRnvzgcyOHYYVFOw==', '龙'), ('dSD_rRhB5wokGtAG6Q6kUukSjHznvwelDhotXNdYORuPcAmDZ_vFfJohFMGeJ9LsplmnmQ0oGdijDutlg5nSoA==', '鼻烟'), ('5JUbN17fNtiXKMrLDfp6eI-F9CNdLQC9Kq7A7RbpzjSUo1nQoZGY1ny1nzG7s6Gc3ihQ5JYDEhSMDkzruN5vGw==', '黑皮'), ('eOeHC1xRWretA6zPQcr8BZ0SvV0Vq6cdvmglHMAHMlZuCUKeZEIK3uSj3zM7HV6btDg2wZFaMQoupAMAUbnKVw==', '鹿なる'), ('zlJKOgNAnMnYWW69kmEmx4n7YD0zk3XFwNTdPac8mga-zXlAGIcN2V2_vz1YoDxb6BFe3Z5d3944cYeUYgMsmw==', '鬼狩奇譚'), ('lVrQjAmxOzLYun422MNB3cVMGL8-gt2s-8g1cjc5v_dUE4A2dQhmNY5WO7tcBkmfH6JA80CA_kvAnbVVO29SJg==', '鬼zuka'), ('D3Ld40S7tg4FXj9Jx5gkOUyuu2A_Bw-5Df4xK77vupRZ4SxgZcwRWN1gtGvpYDFn5_mJ-akaICpBTl9Uut-8hlIusKDa5KG7KicvHPIUIzM=', '鬼kikaikaizero'), ('WqFnpA8wANqb_OcX-RYmyW9bbovxoxR3BWEd7Ft_IRYqpd36sBPV99iHx3gLbcOuM4pItJqQkKmmt5cYat3ocA==', '鬼karikitan'), ('-RKZYmQRXJIHTv_reQczeCFYEZ2nA2gH-7iqfwWzr5uc5hq9c3x-uidh1ylTS-OWYCuqnlYjsY7SZM1wq8zPFckDytSn3tVvT6iG0K67eqQ=', '鬼i-chantoissho!7'), ('-RKZYmQRXJIHTv_reQczeAK4AyQsefTX0YHRW0-TQNQPYxuIILba-x2_IW1mHUm_x5MnBJx3dCPCS2jf1UtRB3K79oYXpruva0ULsMg8oVU=', '鬼i-chantoissho!3')]
_base_cache = ''


def _fetch(url, timeout=45, referer=None):
    last = None
    for _ in range(3):
        try:
            req = urllib.request.Request(url, headers={
                'User-Agent': UA,
                'Referer': referer or 'https://1wk.top/',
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
    seen = set()
    for _ in range(2):
        joined = '\n'.join(out)
        for block in re.findall(r'(?:atob|hashe256)\("([A-Za-z0-9+/=\s]+)"\)', joined):
            block = re.sub(r'\s+', '', block)
            if not block or block in seen:
                continue
            seen.add(block)
            try:
                out.append(base64.b64decode(block).decode('utf-8', 'replace'))
            except Exception:
                pass
    return '\n'.join(out)


def _base():
    global _base_cache
    if _base_cache:
        return _base_cache
    suffix = ''
    try:
        page = _fetch('https://onewkonewk.sexbt.top/%s/onewk.html' % GATE_NO, timeout=30)
        m = re.search(r"\.([A-Za-z0-9-]+\.(?:mp23|ou9)\.top)/'", page)
        if m:
            suffix = m.group(1)
    except Exception:
        suffix = ''
    if not suffix:
        suffix = FALLBACK_SUFFIX
    _base_cache = 'https://onewk.' + suffix
    return _base_cache


def _get(path):
    host = _base()
    return _decode(_fetch(host + path, referer=host + '/'))


def _strip(fragment):
    import html as _html
    text = re.sub(r'<[^>]+>', '', fragment or '')
    return _html.unescape(text).strip()


def _norm_id(ids):
    if isinstance(ids, (list, tuple)):
        return str(ids[0]) if ids else ''
    return str(ids or '')


def _norm_pg(pg):
    try:
        return int(pg)
    except Exception:
        try:
            return int(str(pg).strip())
        except Exception:
            return 1


def _cards(text):
    items = []
    seen = set()
    for block in re.split(r'class="post grid', text or '')[1:]:
        m = re.search(r'href="(/cont\.php\?id=[^"]+)"', block)
        if not m:
            continue
        path = m.group(1)
        if path in seen:
            continue
        seen.add(path)
        tm = re.search(r'<h3[^>]*>\s*<a[^>]*>(.*?)</a>', block, re.S)
        name = _strip(tm.group(1)) if tm else ''
        if not name:
            tm = re.search(r'title="([^"]+)"', block)
            name = _strip(tm.group(1)) if tm else ''
        im = re.search(r'data-src="([^"]+)"', block)
        if not im:
            im = re.search(r'<img[^>]+src="([^"]+)"', block)
        pic = im.group(1) if im else ''
        if pic.endswith('/themes/thumbnail.png'):
            pic = ''
        if not name:
            continue
        items.append({'vod_id': path, 'vod_name': name, 'vod_pic': pic, 'vod_remarks': ''})
    return items


def _pagecount(text, pg, count):
    m = re.search(r'最大页\s*(\d+)', text or '')
    if m:
        try:
            return int(m.group(1))
        except Exception:
            pass
    return pg + 1 if count >= 24 else pg


def _images(text):
    scope = text or ''
    marker = scope.find('article-content')
    if marker >= 0:
        scope = scope[marker:]
    urls = []
    seen = set()
    for url in re.findall(r'https?://[^"\'\s]+?\.(?:webp|jpg|jpeg|png)', scope):
        low = url.lower()
        if 'thumbnail' in low or 'avatar' in low or 'logo' in low:
            continue
        if url in seen:
            continue
        seen.add(url)
        urls.append(url)
    if not urls:
        return []
    folder = urls[0].rsplit('/', 1)[0]
    same = [u for u in urls if u.rsplit('/', 1)[0] == folder]
    if len(same) >= 2:
        urls = same

    def _num(u):
        m = re.search(r'(\d+)\.[A-Za-z]+$', u)
        return int(m.group(1)) if m else 0

    if all(re.search(r'/\d+\.[A-Za-z]+$', u) for u in urls):
        urls = sorted(urls, key=_num)
    return urls


def _imgs_html(raw):
    m = re.search(r"decodeBinaryString\('([01]+)'\)", raw or '')
    if not m:
        return ''
    bits = m.group(1)
    try:
        layer = bytes(int(bits[i:i + 8], 2) for i in range(0, len(bits) - 7, 8))
        text = base64.b64decode(layer).decode('utf-8', 'replace')
        return base64.b64decode(text).decode('utf-8', 'replace')
    except Exception:
        return ''


def _imgs_images(raw):
    html = _imgs_html(raw)
    urls = []
    seen = set()
    for url in re.findall(r'https?://[^"\'\s]+?\.(?:webp|jpg|jpeg|png)', html):
        if url in seen:
            continue
        seen.add(url)
        urls.append(url)
    return urls


def _imgs_next(raw):
    text = _decode(raw)
    m = re.search(r'href="(/imgs\.php\?id=[^"]+)"[^>]*>\s*下一页', text)
    if m:
        return m.group(1)
    return ''


def _walk_imgs(first_path):
    host = _base()
    all_urls = []
    seen_pages = set()
    seen_imgs = set()
    path = first_path
    for _ in range(60):
        if not path or path in seen_pages:
            break
        seen_pages.add(path)
        try:
            raw = _fetch(host + path, referer=host + '/')
        except Exception:
            break
        for url in _imgs_images(raw):
            if url not in seen_imgs:
                seen_imgs.add(url)
                all_urls.append(url)
        path = _imgs_next(raw)
    return all_urls


def _title(text, fallback):
    m = re.search(r'<h3[^>]*>(.*?)</h3>', text or '', re.S)
    name = _strip(m.group(1)) if m else ''
    if not name:
        m = re.search(r'<title>(.*?)</title>', text or '', re.S)
        name = _strip(m.group(1)) if m else ''
        name = re.sub(r'[-_|].*$', '', name).strip()
    return name or fallback


class Spider(BaseSpider):

    def getName(self):
        return '1wk漫画'

    def getDependence(self):
        return []

    def init(self, extend=None):
        pass

    def destroy(self):
        pass

    def homeContent(self, filter=False):
        classes = [{'type_id': 'latest', 'type_name': '最新'}]
        for token, name in TAGS:
            classes.append({'type_id': 'tag:' + token, 'type_name': name})
        return {'class': classes, 'filters': {}}

    def homeVideoContent(self):
        try:
            items = _cards(_get('/index.php?page=1'))
        except Exception:
            items = []
        return {'list': items, 'page': 1, 'pagecount': 0, 'total': 0}

    def categoryContent(self, tid, pg, filter=False, extend=None):
        tid = _norm_id(tid)
        pg = _norm_pg(pg)
        if tid.startswith('tag:'):
            path = '/list.php?id=' + urllib.parse.quote(tid[4:], safe='') + '&page=' + str(pg)
        else:
            path = '/index.php?page=' + str(pg)
        text = _get(path)
        items = _cards(text)
        return {'list': items, 'page': pg,
                'pagecount': _pagecount(text, pg, len(items)),
                'total': 0}

    def detailContent(self, ids):
        path = _norm_id(ids)
        if not path.startswith('/cont.php'):
            return {'list': []}
        text = _get(path)
        imgs = _images(text)
        cover = imgs[0] if imgs else ''
        m = re.search(r'href="(/imgs\.php\?id=[^"]+)"', text)
        play_path = m.group(1) if m else path
        return {'list': [{
            'vod_id': path,
            'vod_name': _title(text, path),
            'vod_pic': cover,
            'vod_actor': '',
            'vod_remarks': '',
            'vod_content': '',
            'vod_tag': 'image',
            'vod_player': '画',
            'vod_play_from': '漫画',
            'vod_play_url': '全集$' + PREFIX + ':' + play_path,
        }]}

    def searchContent(self, key, quick=False, pg=1):
        pg = _norm_pg(pg)
        if pg > 1:
            return {'list': [], 'page': pg, 'pagecount': 1, 'total': 0}
        host = _base()
        page = _get('/search.php')
        code = re.search(r'name="code"\s+value="(\d+)"', page)
        hashed = re.search(r'name="hash"\s+value="([0-9a-fA-F]+)"', page)
        if code and hashed:
            path = ('/search.php?s=' + urllib.parse.quote(str(key)) +
                    '&code=' + code.group(1) + '&hash=' + hashed.group(1))
        else:
            path = '/search.php?s=' + urllib.parse.quote(str(key))
        items = _cards(_get(path))
        return {'list': items, 'page': 1, 'pagecount': 1, 'total': len(items)}

    def playerContent(self, flag, id, vipFlags=None):
        raw = _norm_id(id)
        if '$' in raw:
            raw = raw.split('$', 1)[1]
        host = _base()
        if raw.startswith(PREFIX + ':'):
            path = raw[len(PREFIX) + 1:]
            if path.startswith('/imgs.php'):
                imgs = _walk_imgs(path)
            else:
                imgs = _images(_get(path))
            out = 'pics://' + '&&'.join(imgs)
            return {'parse': 0, 'playUrl': out, 'url': out,
                    'header': {'Referer': host + '/'}, 'vod_player': '画'}
        return {'parse': 0, 'playUrl': raw, 'url': raw,
                'header': {'Referer': host + '/'}}

    def localProxy(self, param):
        return [404, 'text/plain', b'', {}]

    def isVideoFormat(self, url):
        return False

    def manualVideoCheck(self):
        return True

    def action(self, action, params=None):
        return {'code': 0, 'msg': 'ok'}
