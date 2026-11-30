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

CODED_HOT = [['s0BM8p0zgIXmQkgeE_DSbOBo8X--UDBFNwOsdhexRbk=', '单体作品'], ['y3Aqaseb15koEsax1edCSSJ6wHHsipML4N1qvwqPndk=', '最佳女优'], ['0g0X870kYkb94UDvClw6vpGHYWXpAwXb5xeg1N7OvrA=', '漫画改编'], ['Nl2CznQ79wnieeRHwUB1aEdUoF0R9NfYiOPqBR8N0yM=', '新人出道'], ['-t05DjwMaZunA4YNA-Jmbd-ZemqnkFychErzynFTr-8=', '无码破解'], ['U0hUuSSK17CsvKsxS20BCMrstpkwH62pwtlR-PVYUbQ=', '巨乳'], ['YbbyU4lYl83zCs4IRk8CG7NGiu0CRKR_QKbLAW90SbM=', '辣妹'], ['SE3AUYlLQRy8YW2HYNPvOEP8o29K5dULx9-dMaKU9XQ=', '熟女'], ['WUHsN6cHpxdpVlMxI6JfVFwKz6NxBEUgpfS-u-8GqYs=', '人妻'], ['qL8JuNvGgwzwURpsQA0BcffSVmBR1_t5rn-B2tBdxdQ=', '大屁股'], ['ukBS1QNRJiJ2qLHZDd8j-hJORIzxrv1428dBQum60CQ=', '超乳'], ['4-aVfnanj_F0BrRPFw08cAQXMipPZKFqQZIMbeBXItI=', '巨大的根'], ['lxu8_otGBxAxXh3MkSnJXt4vaacVWHiPgy1cQV2bcUY=', '猫耳']]

CODED_MAKERS = [['74b3Y96cMV7sbDoEC9XwFeftHK9rabWNlXHD6pbEjt4jSGnccCEb1shJH7zzY_qf', 'MOODYZ'], ['74b3Y96cMV7sbDoEC9XwFUSK3qO1GBc7uRNJ8_ZOTwA=', 'Madonna'], ['pEENCPRMgLC-33A6TuPdJQQ_Ee3NrniuJR_sEbtPR9E=', 'kawaii'], ['uBbcJRKirtTnKa1bIkiTqORE2ksBOQVGloKXjuIFi1E=', '本中'], ['gBv8n0EwYPxanyMr43H-IdBd7mNqsTX96JikagiDIYE=', 'Fitch'], ['Ue_vqbPKLMDrflNXyliwttO25PUGKinNvp0WxPmPHaE=', 'OPPAI'], ['3NPnLGj_qw59jrq-udFUz8KV6_0y2O0waxFQTIE--IwCy8e5KmbznmVJJ7WSEUXMzIIfLANYxkYtgeGBXkQaow==', 'S1'], ['xMUvy2TDa9CffZ7ENeuS47iwkZr8d0pkXG5V6wQe9Wg=', 'Hunter'], ['6gXGAFHflMIDUk5hLDaVDbeuAcA4b-BdCjaYv7eAu_w=', 'E-BODY'], ['3NPnLGj_qw59jrq-udFUzzPqpuqEUXdxI9IWYCnBBt44_Dvo2JpeCKc0bD2Wyyl7', 'Attackers']]

UNC_HOT = [['s0BM8p0zgIXmQkgeE_DSbOBo8X--UDBFNwOsdhexRbk=', '单体作品'], ['U0hUuSSK17CsvKsxS20BCMrstpkwH62pwtlR-PVYUbQ=', '巨乳'], ['YbbyU4lYl83zCs4IRk8CG7NGiu0CRKR_QKbLAW90SbM=', '辣妹'], ['SE3AUYlLQRy8YW2HYNPvOEP8o29K5dULx9-dMaKU9XQ=', '熟女'], ['WUHsN6cHpxdpVlMxI6JfVFwKz6NxBEUgpfS-u-8GqYs=', '人妻'], ['qL8JuNvGgwzwURpsQA0BcffSVmBR1_t5rn-B2tBdxdQ=', '大屁股']]

UNC_MAKERS = [['VoGqi845Nbaa1ZCUMR7UGNcD3C_XAn26quW5v0ngj2Q=', 'muramura'], ['LQcj0l2zj44TRz-6xoIbUAf-0heyYHdEqMfroIYV-fo=', 'heyzo'], ['9kh2UGZLZ9G-TQgxGHKrZb6YoAJYM6A2MJJg1ObGaTg=', '1pondo'], ['KkSf0LBST-uk-MhGTona8Otpk90pptjHEvphk3o6tis=', 'caribbeancom'], ['eRmON1dLcOC4ljfhHsWyMTcvOCiIB03-QxeOZ7Tof9c=', '人妻斬り']]

FC2_HOT = [('U0hUuSSK17CsvKsxS20BCMrstpkwH62pwtlR-PVYUbQ=', '巨乳'), ('YbbyU4lYl83zCs4IRk8CG7NGiu0CRKR_QKbLAW90SbM=', '辣妹'), ('SE3AUYlLQRy8YW2HYNPvOEP8o29K5dULx9-dMaKU9XQ=', '熟女'), ('WUHsN6cHpxdpVlMxI6JfVFwKz6NxBEUgpfS-u-8GqYs=', '人妻'), ('qL8JuNvGgwzwURpsQA0BcffSVmBR1_t5rn-B2tBdxdQ=', '大屁股'), ('ukBS1QNRJiJ2qLHZDd8j-hJORIzxrv1428dBQum60CQ=', '超乳'), ('lxu8_otGBxAxXh3MkSnJXt4vaacVWHiPgy1cQV2bcUY=', '猫耳')]

MYAV_TAGS = [('ZQltuOlljHgRpfJpmthKYIsgkGq6c8ZCQKNg3CJy_NbTj_JfnCErjIu7ksHRTEALhdWK1RMqFAPnyx_rVGQ7gg==', '日本精品'), ('wqe4zh6yg0suyl0M7HiAA5SLjgJAFVh-TnJw9mp0sID17ESd6zNVwgfFbFUW-TrRuPQfz2b_gV1C9ZT1TQHMwg==', '韩国御姐'), ('o0KiQNJ7ioHSACvdtAHJ-5ON107VIfFSpNfagkXasn1QynZv0I_mq-AZpEqWqYIojSfH7IKnpVEhqTgLqclrJQ==', '闷骚护'), ('Lof8nm207syAUum4_oBcY1KhI-fQtcA3EeGULyiDoFraDSE-TOK5av-ifmuM1plLgMy2R5q-TWNx-mIlrXphIQ==', '野外露出'), ('290L_2f5k6b2AlJghefMMBCSbySTT8Ws1qe90_--4fdV0-cV26JuVgUsnl29iY3aGxoA36NMQf-JAxHE-rV7Mg==', '萝莉少女'), ('Q6ixlj-Zoj5OLykb_zWkmBjRXcBEb7nQUeBsdfWCIaTsWFVxdBOoV76-4juw5Ymvj3HidolUnsBDnlXlDktzRg==', '网红流出'), ('fRZmCPnAp_KPpJjhclmdiq369AGj1BfsUMp3ruJfIG31F5z4CY9yxbCEVqligLplSrsaxiVE2QrPtL2-v9ugDQ==', '欧美精品'), ('BWckNG_VT9FV4rNQ-kKfbcW_A7jdk9lhn6f0AAPwjGJagN4wlsn_m53oU1A-AzMSDizwzcypjcPe_AxBRpNqGg==', '强奸乱伦'), ('VMuu2r__hv95ymhc21UHi11paEteUIWlB_wDCuiVGqrOxJawfWyC7pDqsESHIBagzwX1wd8Z7a_2ZljBiZok6g==', '东南亚AV'), ('Xzb4Sej8TubLz5aj9NNiYvXE3BSpqmenM60I15nQzGZb7Omg5coh_dostV4XtTUEnZ8-WR2lgnWlpIYE0BNW2w==', '人妻熟女'), ('DInkZebRsHLFvQjL_mhZU5PIbs592mL0dL9uDREerpqRVBuimKgeG-tH3L55C14Ygfoub0d6t1ElU1bw49rMTA==', '女优系列'), ('Cos7XUu5tK-eNrjG0LtcAU8WVlrBdDnVVcx-13eKGSa-34lsd6B8FocdqdUGdSFkM8m3kTtKnF9P3KOAQGk-bA==', '巨乳美乳'), ('dqtdEFEZcjAdQ9k-UPN_1aJGzmfTb6qECBEzW80DPdBUUiJNsgeS0SMkS32xOBMUy0zpgld-puYe3k8wzlUuTg==', '恋腿狂魔'), ('1dwCqvVjGTSJByD7cLvTAwrYNY2SIj79Vh6l_sZ1iGdyPGris7Tuxvtf-wWG_797qIZU5rBG4FPObE3VZh6UMA==', '口交颜射'), ('YgaQVd9Z55JTRXsdVcO-lIBUKCfuEpsk-zKs5Vr4_Z0WmxCZ2Z1ub73pHfR3us4vISE-oQpqZX5BdsKQH7xE9w==', '欺辱凌辱'), ('jgTqwXbL5L5NeIuFRL01q_IsQ0u41YV8qwPOgkPf89DEE_ahyEBlhiMjBeXuxuUb9V_qKkbJG2Zd1Q1KYgXdUA==', '亚洲有码'), ('50X87iYnbn3cnTbmcQxBCCVuSX_a00KTHmj-7myOuhP0F-uSn_Ms32W_ZWs7MnliqlxIRWmTjNxTNoYOzKRXFA==', '风情旗袍'), ('hKm8NOAx2cwTDPjjGJLMfI2BY52mXPJ2CmA2JlqlKGlkRET0zizvZrGNStXUUHjSClQGPUNuzRQtMQEJsPH6-g==', '中文字幕'), ('DJqE0zIVJUTenk3gmzzirEH8wuRhyEJChbTIw4A7Y2-TWHhMAQepGj56GKa3EKCWFIqZYPuNasaFubcPKihuyQ==', '成人动漫'), ('4NAHsoSc44dePhMA0dGCwZe9qJokqVvtVyHbXQguQYoPdMUc0BuR0k_pbN4XLJW0xxorbkO0R2uNP80Ux4KlYQ==', '男同性恋'), ('tvndC6ZDEwmtOa_jYif4cCvXYDlu7muO4OojkU79AV3zyw91Fn9-6ckxm2VEwf4ZyrVv95o6bo41RT4l_A2t0Q==', '亚洲无码'), ('JJLVAWy4SVVtLyZcNqcT7I__oEUsU9bZQbTsoDancQJ7_8Jf4LOdQ8_v2CgQ7fQyuGpUGfS--fvo3WpeTmQnnw==', '传媒出品'), ('xBhyX4cqNOX4OMMZ64n7n_sUSEzIIgemCeKRljGPqtpbKWteRgDsf9yU3Sq5WD3IuwzhCHl5ID0Rc1vNKmKARQ==', '伦理三级'), ('SeOrHGp1jvNEuhzBxCrdEV3TYFaAWF_mLnl9ipm43NnumCLUPBVKbezOv1y_m9mqorS1fdissuCO_DDro8J2eQ==', '台湾辣妹'), ('jujM9UoqzGjUNX--BqpQhT3bk29zKKknRf1wHBMTzNP2JEDJM9QlYIT9Nq5lOT7RvbSzhtraIkAgf6YRWDMtEA==', '网曝门'), ('FDMXIxks3e2kMRw_AxGXXLpjk2nnmmXYF87FH3atA9mz_p22d_6XmEYV7sUY65FuiGnJarAuJt37ie8Fg11zfw==', '国产色情'), ('84ZrsuMvrr38BZT6_BWIR_Dz778i7ugxlbeFlmJbE3ENp1-JSBm2Fm7ax8F8m__w_AcXmPmXyHcT5hyLPqYENg==', '主播直播'), ('yJhroGnb3RePlkxAgr8Ah3PjR_A4XWhNLFhIaJtHuRQoi84hMbUr94YSH05qXk6jcXxfUzVSy8X-nZjsrzw4qg==', '剧情介绍'), ('tZ3J6ptMaphU6w1dzjABzkJhXw67cF_oOqKrO8GKtm6hAkInWG8sLN14634prwD5N5PqFrZX-bcjQE38eI8TfQ==', '唯美港姐'), ('fKdL2-T4TLRhND1jLezJpgPn9t84il7uyPRCVLnQ-ZR7QWEmdhXc7La45psT7B6eOhpkaZuguy_Km6K9ICvIlg==', '古装扮演'), ('H84DAn4rBflKbmAJgS13Ko6-yhihPgZyPLvQfwi2iFvKM2MRXksa23fnKrjr7ecNWvA6oGXfGTaQ1NZ1FnAXwQ==', '多人多P'), ('KNX9_GhRw2K-Jnyw-tjSHlsGPlRzk2-rAZON8J4PB_nZPTU5SDrlHvJq-n9Ns0489C_wfogXdbPgsb1XS6xnOg==', 'Cosplay'), ('UzLepCG02-2ghTLk2hczL9aHoad1_8yS3FwSx42ex8cIfBIwUnK8MQXvV6GZ1Lrt-9ss_RhhF2_m9thcvi25fw==', '可爱学生'), ('i-lauZZ7_GV1rZDut8XTj62QzqMNy1xwEjZ46u9Ajd05BiOGjsYOck7NZBf7t4re5sPXw5Pj0TrtL5-cQ1AHww==', '瑜伽裤'), ('BziiLnO9YOj_V7q63zPngynS7rDZ10mVH5XNhdltaYrOY18zrJ6Gv9idXovYtPzg28WViKgiou2eBKgMDmr25g==', '兽耳系列'), ('l6yrq87mKUq3J_LCnv8p_wCJfMwfP_K0ZJUDss96zFyeOKv7O8RHiHRLkSIMTPs0fqiQL2eYd-q25fECGbynmw==', '女同性恋'), ('wPTcPztSqHNwqMR3wrW_Vmx60Y0pAih3NJaQZ3m3e3mpjqmY7uWeyTa-C5bqTFuuJouzVvPMr_JYWJal5xzMMA==', '91探花'), ('o-G9tsS05twJTe6iTA_ZKzpI8NftmUJlB8330nF3JAp1P4Vuk3b5Os29IVbi54gfNHSsc4sfgT9X1PLHGa953w==', '素人自拍'), ('sRoGhJehAsLzcR4ZZQwfMYd6tmpX9pCzzvVE_xoyjNVfQu6G6T0MRyjTPlYBT0cSRX2qACZfZWNfB_S01-syEg==', '自拍偷拍'), ('mYnjC3yinEDsq6-opdWqCLNH5Zq9sItL2KcSZJtrQpeiJfUcB74eMB1Dt__tcM9cFxPcCrJDzYU228GzPjy1-g==', '制服丝袜'), ('o0KiQNJ7ioHSACvdtAHJ-5ON107VIfFSpNfagkXasn1QynZv0I_mq-AZpEqWqYIojSfH7IKnpVEhqTgLqclrJQ==', '闷骚护士'), ('NSopWanaB5TZulFyZaXNOu8VOttEFIS6uLi9nTqmprOOzI8iCB3uRSF669JBk1YBUUAVftw51s39yQD9_fvTsQ==', '精品推荐'), ('OXUS896NeeQWNWyLUBObAMvXh0fPnvpiyUj-n4gauNpcoTCSF0snfqVm085CuHHAzR8xHigaD2l7TPsmcsP9Vg==', '过膝袜')]

MYAV_YEARS = [('7Mn70Vpf0eC6duIcbeIJE8DwOLjgN8oLUZ4Lmu6wSbdZjWrWtZNqGxXm83nDKQuDcLXXf_e6tPQoBlCnvaWyBg==', '2026'), ('So3bxZbE5EWsWxx9_YB1NpNEBWXpf74yklKFeZkd1UFnuBAeDJWR2vuluXwNbWPE00k-TQafaBzNU4xNW_72QA==', '2025'), ('gJumhF7V1f_60Pl3COOnr8KFlgF7tQZWGMrzozxzETaDifFShPuFVBF_BLNhNddhOMlO7USg0mxyAFI4yJ1q4A==', '2024'), ('qJhbXWm0DTTcf0-cyIv_Mkpa1Xh70pxWRhvI57jJAi7KM9UDra0JmhP45c5lv1K386t_xBoI1WCTcSenVC__Jg==', '2023'), ('D3hit-b0b5q3wf7MYvawAT9jRnT5KFiMCtrRcvIl7C6l91UaKQUJTDfrp4nHpbajNatW3wcyC8WKZdTkpQZIqw==', '2022'), ('WmHfV5Mr5a0k0JxSV-e6d8mQVhiFCVMewrY3USw1U0sBhPLH4l-1f6M7-zaHB5MnUWITCthgarQkOl6fG_JtRw==', '2018'), ('T0iMuu6qvW1f9cBgdLv33opNlTKCBZ7sEyDhRPfi52XuqAZTyNB4cGd5nL8azHEaXV06uQjARCVk3YjkUuDZUw==', '2000')]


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
    'unc': [str(y) for y in range(2026, 2015, -1)],
    'fc2': [str(y) for y in range(2026, 2015, -1)],
}

CAT_TOKENS = {
    'maker': 'rpCNLOP1WDRnR2LjHsExtQ==',
    'actress': '0TActtgu02YfLieZ7SleLw==',
    'actor': 'a3oteztILfkYtQWe89XV3w==',
    'tag': '6Wvt3eOMji5M_tHU6HuewA==',
}
INDEXES = {
    'idx:coded_maker': ('main', '/cat.py', 'maker', '有码·片商索引'),
    'idx:coded_actress': ('main', '/cat.py', 'actress', '有码·女优索引'),
    'idx:coded_actor': ('main', '/cat.py', 'actor', '有码·男优索引'),
    'idx:coded_tag': ('main', '/cat.py', 'tag', '有码·TAG索引'),
    'idx:western_maker': ('main', '/western_cat.java', 'maker', '欧美·片商索引'),
    'idx:western_actress': ('main', '/western_cat.java', 'actress', '欧美·女优索引'),
    'idx:western_tag': ('main', '/western_cat.java', 'tag', '欧美·TAG索引'),
    'idx:domestic_actress': ('main', '/domestic_cat.py', 'actress', '国产·女优索引'),
    'idx:domestic_tag': ('main', '/domestic_cat.py', 'tag', '国产·TAG索引'),
    'idx:unc_actress': ('unc', '/cat.py', 'actress', '无码·女优索引'),
    'idx:unc_tag': ('unc', '/cat.py', 'tag', '无码·TAG索引'),
    'idx:fc2_series': ('fc2', '/cat.py', 'maker', 'FC2·系列索引'),
    'idx:fc2_tag': ('fc2', '/cat.py', 'tag', 'FC2·TAG索引'),
}
GROUPS = {
    'grp:coded_hot': ('有码·热门标签', 'main', '/t/', CODED_HOT),
    'grp:coded_makers': ('有码·片商新番', 'main', '/t/', CODED_MAKERS),
    'grp:unc_hot': ('无码·热门标签', 'unc', '/list/', UNC_HOT),
    'grp:unc_makers': ('无码·片商新番', 'unc', '/list/', UNC_MAKERS),
    'grp:fc2_hot': ('FC2·热门标签', 'fc2', '/t/', FC2_HOT),
}
RANKS = {
    'rank:daily': ('排行榜·日榜', 'daily'),
    'rank:weekly': ('排行榜·周榜', 'weekly'),
    'rank:monthly': ('排行榜·月榜', 'monthly'),
}

ZONE_GATE = {'unc': '10', 'myav': '03', 'fc2': '04'}
ZONE_FALLBACK = {'unc': 'u10.mp23.top', 'myav': 'v03.mp23.top', 'fc2': 'f04.ou9.top'}
_zone_bases = {}


def _md5(text):
    return hashlib.md5(text.encode('utf-8')).hexdigest()


def _fetch(url, timeout=45, referer=None):
    last = None
    for _ in range(3):
        try:
            req = urllib.request.Request(url, headers={
                'User-Agent': UA,
                'Referer': referer or (BASE + '/'),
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


def _zone_base(zone):
    if zone == 'main':
        return BASE
    cached = _zone_bases.get(zone)
    if cached:
        return cached
    suffix = ''
    try:
        page = _fetch('https://onewkonewk.sexbt.top/%s/onewk.html'
                      % ZONE_GATE[zone], timeout=30)
        m = re.search(r"\.([A-Za-z0-9-]+\.(?:mp23|ou9)\.top)/'", page)
        if m:
            suffix = m.group(1)
    except Exception:
        suffix = ''
    if not suffix:
        suffix = ZONE_FALLBACK[zone]
    base = 'https://onewk.' + suffix
    _zone_bases[zone] = base
    return base


def _get(zone, path):
    host = _zone_base(zone)
    return _decode(_fetch(host + path, referer=host + '/'))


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


def _card_from_block(block, prefixes):
    path = ''
    for prefix in prefixes:
        m = re.search(r'href="(' + re.escape(prefix) + r'[^"]+)"', block)
        if m:
            path = m.group(1)
            break
    if not path:
        return None
    tm = re.search(r'<h3[^>]*>\s*<a[^>]*>(.*?)</a>', block, re.S)
    name = _strip(tm.group(1)) if tm else ''
    if not name:
        tm = re.search(r'title="([^"]+)"', block)
        name = _strip(tm.group(1)) if tm else ''
    im = re.search(r'data-src="([^"]+)"', block)
    if not im:
        im = re.search(r'<img[^>]+src="([^"]+)"', block)
    pic = im.group(1) if im else ''
    if pic.endswith('/themes/thumbnail.png') or pic.endswith('.svg'):
        pic = ''
    spans = [_strip(s) for s in re.findall(r'<span class="time">(.*?)</span>', block, re.S)]
    spans = [s for s in spans if s]
    return path, name, pic, spans


def _cards(text, tid):
    prefix = SECTIONS[tid][3]
    items = []
    for block in re.split(r'class="post grid', text or '')[1:]:
        got = _card_from_block(block, [prefix])
        if not got:
            continue
        path, name, pic, spans = got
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
                'vod_id': tid + ':' + path,
                'vod_name': name,
                'vod_pic': pic,
                'vod_remarks': remarks,
                '_path': path,
            })
    return items


def _main_list_cards(text):
    items = []
    for block in re.split(r'class="post grid', text or '')[1:]:
        got = _card_from_block(block, ['/c/', '/c3/', '/c4/'])
        if not got:
            continue
        path, name, pic, spans = got
        remarks = next((s for s in spans if _is_date(s)), '')
        if path.startswith('/c3/'):
            vid = 'domestic:' + path
        elif path.startswith('/c4/'):
            vid = 'western:' + path
        else:
            code = ''
            for span in spans:
                if _is_code_like(span):
                    code = span
            if not code:
                continue
            vid = code
        items.append({
            'vod_id': vid,
            'vod_name': name,
            'vod_pic': pic,
            'vod_remarks': remarks,
            '_path': path,
        })
    return items


def _zone_cards(text, zone):
    prefixes = {
        'unc': ['/cont/'],
        'fc2': ['/c/'],
        'myav': ['/cont.php?id='],
    }[zone]
    items = []
    for block in re.split(r'class="post grid', text or '')[1:]:
        got = _card_from_block(block, prefixes)
        if not got:
            continue
        path, name, pic, spans = got
        remarks = next((s for s in spans if _is_date(s)), '')
        if not remarks and spans:
            remarks = spans[0]
        items.append({
            'vod_id': zone + ':' + path,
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
    unc = [_filter_entry('year', '年份', SECTION_YEARS['unc'])]
    fc2 = [_filter_entry('year', '年份', SECTION_YEARS['fc2'])]
    return {'coded': coded, 'western': western, 'domestic': domestic,
            'unc': unc, 'fc2': fc2}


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
    if tid in SECTIONS:
        years = SECTION_YEARS[tid]
        year = (extend.get('year') or '').strip() or years[0]
        tag = (extend.get('tag') or '').strip()
        params = ['year=' + _md5(year),
                  'tag=' + (_md5(tag) if tag else 'all'),
                  'other=all', 'ytype=1', 'sort=DESC', 'page=' + str(pg)]
        return BASE + SECTIONS[tid][1] + '?' + '&'.join(params)
    years = SECTION_YEARS[tid]
    year = (extend.get('year') or '').strip() or years[0]
    host = _zone_base(tid)
    if tid == 'unc':
        path = '/index.php'
    else:
        path = '/default.cpp'
    params = ['year=' + _md5(year), 'tag=all', 'other=all',
              'ytype=1', 'sort=DESC', 'page=' + str(pg)]
    return host + path + '?' + '&'.join(params)


def _search_token(zone, search_path):
    host = _zone_base(zone)
    page = _decode(_fetch(host + search_path, referer=host + '/'))
    code = re.search(r'name="code"\s+value="(\d+)"', page)
    hashed = re.search(r'name="hash"\s+value="([0-9a-fA-F]+)"', page)
    if not code or not hashed:
        return None
    return code.group(1), hashed.group(1)


def _search_cards(tid, keyword):
    if tid in SECTIONS:
        zone, path = 'main', SECTIONS[tid][2]
    elif tid == 'unc':
        zone, path = 'unc', '/search.php'
    elif tid == 'fc2':
        zone, path = 'fc2', '/search.php'
    else:
        return []
    token = _search_token(zone, path)
    if token is None:
        return []
    host = _zone_base(zone)
    url = (host + path + '?s=' + urllib.parse.quote(str(keyword)) +
           '&code=' + token[0] + '&hash=' + token[1])
    text = _decode(_fetch(url, referer=host + '/'))
    if tid in SECTIONS:
        return _cards(text, tid)
    return _zone_cards(text, tid)


def _myav_search_cards(keyword):
    host = _zone_base('myav')
    token = _search_token('myav', '/search.php')
    if token is not None:
        url = (host + '/search.php?s=' + urllib.parse.quote(str(keyword)) +
               '&code=' + token[0] + '&hash=' + token[1])
    else:
        url = host + '/search.php?s=' + urllib.parse.quote(str(keyword))
    text = _decode(_fetch(url, referer=host + '/'))
    return _zone_cards(text, 'myav')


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


def _magnets(text):
    start = text.find('id="Magnet-cont"')
    if start < 0:
        return []
    end = text.find('</table>', start)
    scope = text[start:end if end > start else len(text)]
    out = []
    seen = set()
    for row in re.findall(r'<tr[^>]*>([\s\S]*?)</tr>', scope):
        m = re.search(r'<a[^>]+id="([A-Za-z0-9+/=]+)"[^>]*>(.*?)</a>', row, re.S)
        if not m:
            continue
        try:
            url = _html.unescape(base64.b64decode(m.group(1)).decode('utf-8', 'replace')).strip()
        except Exception:
            continue
        if not url.startswith('magnet:') or url in seen:
            continue
        seen.add(url)
        label_cell = row.split('<a')[0]
        tags = [_strip(s) for s in re.findall(r'<span[^>]*>(.*?)</span>', label_cell, re.S)]
        tags = [t for t in tags if t]
        if not tags:
            label = _strip(label_cell)
            tags = [t for t in re.split(r'[\s,，]+', label) if t and t not in ('标签',)]
        parts = re.findall(r'\[([^\]]*)\]', _strip(m.group(2)))
        name = parts[0] if len(parts) > 0 else ''
        size = parts[1] if len(parts) > 1 else ''
        date = parts[2].replace('-', '') if len(parts) > 2 else ''
        if not re.fullmatch(r'\d{8}', date or ''):
            date = ''
        out.append({'name': name, 'url': url, 'sizeLabel': size,
                    'quality': '', 'date': date, 'tags': tags})
    return out


_META_LABELS = ('番號', '发布时间', '時長', '导演', '片商', '系列', '類別', '演員', '男优')


def _parse_detail(vid, text):
    title_m = re.search(r'--\[([^\]]*)\]([^\n<]*)', text)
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
    if mp4 and not mp4.startswith('http'):
        mp4 = ''
    poster = sample.group(2) if sample and sample.group(2) else ''
    cover = poster
    if not cover:
        og = re.search(r'property="og:image"\s+content="([^"]+)"', text)
        if og:
            cover = og.group(1)
    actors = [a for a in (meta.get('演員', ''), meta.get('男优', '')) if a]
    pubdate = meta.get('发布时间', '')
    magnets = _magnets(text)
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
    if magnets:
        vod['magnets'] = magnets
    if not mp4 and not magnets and _is_date(pubdate):
        today = time.strftime('%Y-%m-%d')
        if pubdate > today:
            vod['vod_warning'] = '尚未上线（预计 %s 上线），站方暂未提供播放与磁力' % pubdate
    return vod


def _myav_stream(text):
    m = re.search(r'initFluidPlayer\(\s*"[^"]*",\s*"([01]{40,})"', text)
    if m:
        bits = m.group(1)
        try:
            raw = bytes(int(bits[i:i + 8], 2) for i in range(0, len(bits) - 7, 8))
            layer = base64.b64decode(raw).decode('utf-8', 'replace')
            url = base64.b64decode(layer).decode('utf-8', 'replace')
            if url.startswith('http'):
                return url
        except Exception:
            pass
    m = re.search(r'initFluidPlayer\(\s*"[^"]*",\s*"(https?://[^"]+)"', text)
    if m:
        return m.group(1)
    m = re.search(r'(https?://[^"\'\s]+\.m3u8[^"\'\s]*)', text)
    return m.group(1) if m else ''


def _parse_myav_detail(vid, text, raw=''):
    name = ''
    tm = re.search(r'atob\("([A-Za-z0-9+/=]+)"\)\)\);document\.title', raw or '')
    if tm:
        try:
            name = _strip(base64.b64decode(tm.group(1)).decode('utf-8', 'replace'))
        except Exception:
            name = ''
    if not name:
        title_m = re.search(r'<title>(.*?)</title>', text, re.S)
        name = _strip(title_m.group(1)) if title_m else ''
        name = re.sub(r'[-_|].*$', '', name).strip() if name else ''
    if not name:
        h = re.search(r'<h1[^>]*>(.*?)</h1>', text, re.S)
        name = _strip(h.group(1)) if h else ''
    if not name:
        name = vid
    cover = ''
    og = re.search(r'property="og:image"\s+content="([^"]+)"', text)
    if og:
        cover = og.group(1)
    stills = []
    seen = set()
    for url in re.findall(r'(?:data-src|src)="(https?://[^"]+?\.(?:jpg|jpeg|png|webp))"', text):
        if 'thumbnail' in url or url in seen:
            continue
        seen.add(url)
        stills.append(url)
    if not cover and stills:
        cover = stills[0]
    vod = {
        'vod_id': vid,
        'vod_name': name,
        'vod_pic': cover,
        'vod_content': '',
        'stills': stills[:24],
    }
    stream = _myav_stream(text)
    if stream:
        vod['vod_play_from'] = '1wk在线'
        vod['vod_play_url'] = '正片$' + stream
    return vod


def _index_cards(text, zone):
    items = []
    for href, img, name in re.findall(
            r'class="name"[^>]*href="([^"]+)"[^>]*>\s*<img[^>]*data-src="([^"]*)"[^>]*/>(?:\s*<br\s*/?>)?\s*<p>([^<]+)</p>',
            text or ''):
        pic = img if img and not img.endswith('/themes/avatar.png') else ''
        items.append({
            'vod_id': 'lst:' + zone + ':' + href,
            'vod_name': _strip(name),
            'vod_pic': pic,
            'vod_remarks': '',
            'vod_tag': 'folder',
        })
    if not items:
        for href, name in re.findall(
                r'class="name"[^>]*href="([^"]+)"[^>]*>(?:(?!</a>).)*?<p>([^<]+)</p>',
                text or '', re.S):
            items.append({
                'vod_id': 'lst:' + zone + ':' + href,
                'vod_name': _strip(name),
                'vod_pic': '',
                'vod_remarks': '',
                'vod_tag': 'folder',
            })
    return items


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


def _classes():
    classes = [
        {'type_id': 'coded', 'type_name': '有码'},
        {'type_id': 'grp:coded_hot', 'type_name': '有码·热门标签'},
        {'type_id': 'grp:coded_makers', 'type_name': '有码·片商新番'},
        {'type_id': 'idx:coded_maker', 'type_name': '有码·片商索引'},
        {'type_id': 'idx:coded_actress', 'type_name': '有码·女优索引'},
        {'type_id': 'idx:coded_actor', 'type_name': '有码·男优索引'},
        {'type_id': 'idx:coded_tag', 'type_name': '有码·TAG索引'},
        {'type_id': 'western', 'type_name': '欧美'},
        {'type_id': 'idx:western_maker', 'type_name': '欧美·片商索引'},
        {'type_id': 'idx:western_actress', 'type_name': '欧美·女优索引'},
        {'type_id': 'idx:western_tag', 'type_name': '欧美·TAG索引'},
        {'type_id': 'domestic', 'type_name': '国产'},
        {'type_id': 'idx:domestic_actress', 'type_name': '国产·女优索引'},
        {'type_id': 'idx:domestic_tag', 'type_name': '国产·TAG索引'},
        {'type_id': 'unc', 'type_name': '无码'},
        {'type_id': 'grp:unc_hot', 'type_name': '无码·热门标签'},
        {'type_id': 'grp:unc_makers', 'type_name': '无码·片商新番'},
        {'type_id': 'idx:unc_actress', 'type_name': '无码·女优索引'},
        {'type_id': 'idx:unc_tag', 'type_name': '无码·TAG索引'},
        {'type_id': 'fc2', 'type_name': 'FC2磁力查询'},
        {'type_id': 'grp:fc2_hot', 'type_name': 'FC2·热门标签'},
        {'type_id': 'idx:fc2_series', 'type_name': 'FC2·系列索引'},
        {'type_id': 'idx:fc2_tag', 'type_name': 'FC2·TAG索引'},
        {'type_id': 'rank:daily', 'type_name': '排行榜·日榜'},
        {'type_id': 'rank:weekly', 'type_name': '排行榜·周榜'},
        {'type_id': 'rank:monthly', 'type_name': '排行榜·月榜'},
        {'type_id': 'myav', 'type_name': '视频在线'},
    ]
    for token, name in MYAV_TAGS:
        classes.append({'type_id': 'myavtag:' + token, 'type_name': '视频·' + name})
    for token, name in MYAV_YEARS:
        classes.append({'type_id': 'myavtag:' + token, 'type_name': '视频·' + name + '年'})
    return classes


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
        items = []
        try:
            items = _cards(_decode(_fetch(BASE + '/default.cpp?page=1')), 'coded')
        except Exception:
            items = []
        return {'class': _classes(), 'list': _public(items), 'filters': _build_filters()}

    def homeVideoContent(self):
        try:
            items = _cards(_decode(_fetch(BASE + '/default.cpp?page=1')), 'coded')
        except Exception:
            items = []
        return {'list': _public(items)}

    def categoryContent(self, tid, pg, filter=False, extend=None):
        tid = str(tid or 'coded')
        pg = _norm_pg(pg)
        if tid.startswith('grp:'):
            group = GROUPS.get(tid)
            if group is None or pg > 1:
                return {'list': [], 'page': pg, 'pagecount': 1, 'limit': 0, 'total': 0}
            _, zone, prefix, entries = group
            items = [{
                'vod_id': 'lst:' + zone + ':' + prefix + token,
                'vod_name': name,
                'vod_pic': '',
                'vod_remarks': '',
                'vod_tag': 'folder',
            } for token, name in entries]
            return {'list': items, 'page': 1, 'pagecount': 1,
                    'limit': len(items), 'total': len(items)}
        if tid.startswith('idx:'):
            spec = INDEXES.get(tid)
            if spec is None:
                return {'list': [], 'page': pg, 'pagecount': 1, 'limit': 0, 'total': 0}
            zone, cat_path, kind, _ = spec
            url_path = (cat_path + '?type=' + urllib.parse.quote(CAT_TOKENS[kind], safe='')
                        + '&page=' + str(pg))
            text = _get(zone, url_path)
            items = _index_cards(text, zone)
            return {'list': items, 'page': pg,
                    'pagecount': _pagecount(text, pg, len(items)),
                    'limit': len(items), 'total': pg * PAGE_SIZE}
        if tid.startswith('lst:'):
            rest = tid[4:]
            zone, _, path = rest.partition(':')
            if zone not in ('main', 'unc', 'fc2', 'myav'):
                zone = 'main'
            sep = '&' if '?' in path else '?'
            text = _get(zone, path + sep + 'sort=DESC&page=' + str(pg))
            if zone == 'main':
                items = _main_list_cards(text)
            elif zone == 'myav':
                items = _zone_cards(text, 'myav')
            else:
                items = _zone_cards(text, zone)
            return {'list': _public(items), 'page': pg,
                    'pagecount': _pagecount(text, pg, len(items)),
                    'limit': len(items), 'total': pg * PAGE_SIZE}
        if tid.startswith('rank:'):
            spec = RANKS.get(tid)
            if spec is None:
                return {'list': [], 'page': pg, 'pagecount': 1, 'limit': 0, 'total': 0}
            text = _decode(_fetch(BASE + '/top100.php?type=' + spec[1] + '&page=' + str(pg)))
            items = _cards(text, 'coded')
            return {'list': _public(items), 'page': pg,
                    'pagecount': _pagecount(text, pg, len(items)),
                    'limit': len(items), 'total': pg * PAGE_SIZE}
        if tid.startswith('myavtag:'):
            token = tid[len('myavtag:'):]
            host = _zone_base('myav')
            text = _get('myav', '/list.php?id=' + urllib.parse.quote(token, safe='')
                        + '&page=' + str(pg))
            items = _zone_cards(text, 'myav')
            return {'list': _public(items), 'page': pg,
                    'pagecount': _pagecount(text, pg, len(items)),
                    'limit': len(items), 'total': pg * PAGE_SIZE}
        if tid == 'myav':
            text = _get('myav', '/index.php?page=' + str(pg))
            items = _zone_cards(text, 'myav')
            return {'list': _public(items), 'page': pg,
                    'pagecount': _pagecount(text, pg, len(items)),
                    'limit': len(items), 'total': pg * PAGE_SIZE}
        if tid in ('unc', 'fc2'):
            text = _decode(_fetch(_category_url(tid, pg, extend or {}),
                                  referer=_zone_base(tid) + '/'))
            items = _zone_cards(text, tid)
            return {'list': _public(items), 'page': pg,
                    'pagecount': _pagecount(text, pg, len(items)),
                    'limit': len(items), 'total': pg * PAGE_SIZE}
        if tid not in SECTIONS:
            tid = 'coded'
        text = _decode(_fetch(_category_url(tid, pg, extend or {})))
        items = _cards(text, tid)
        return {'list': _public(items), 'page': pg,
                'pagecount': _pagecount(text, pg, len(items)),
                'limit': len(items), 'total': pg * PAGE_SIZE}

    def _detail(self, zone, path, vid):
        if zone == 'myav':
            host = _zone_base('myav')
            raw = _fetch(host + path, referer=host + '/')
            return {'list': [_parse_myav_detail(vid, _decode(raw), raw)]}
        text = _get(zone, path)
        return {'list': [_parse_detail(vid, text)]}

    def detailContent(self, ids):
        vid = _norm_id(ids).strip()
        if not vid:
            return {'list': []}
        for zone in ('western', 'domestic', 'unc', 'fc2', 'myav'):
            prefix = zone + ':'
            if vid.startswith(prefix):
                return self._detail(zone if zone in ('unc', 'fc2', 'myav') else 'main',
                                    vid[len(prefix):], vid)
        if vid.startswith('/c'):
            return self._detail('main', vid, vid)
        for tid in ('coded', 'unc', 'fc2'):
            try:
                hits = _search_cards(tid, vid)
            except Exception:
                hits = []
            path = ''
            zone = 'main'
            for hit in hits:
                hv = hit.get('vod_id', '')
                if tid == 'coded':
                    if _code_key(hv) == _code_key(vid):
                        path = hit.get('_path', '')
                        break
                elif hv.startswith(tid + ':'):
                    path = hit.get('_path', '')
                    zone = tid
                    break
            if path:
                return self._detail(zone, path, vid)
        return {'list': []}

    def searchContent(self, key, quick=False, pg=1):
        pg = _norm_pg(pg)
        if pg > 1:
            return {'list': [], 'page': pg, 'pagecount': 1, 'limit': 0, 'total': 0}
        items = []
        for tid in ('coded', 'western', 'domestic', 'unc', 'fc2'):
            try:
                items.extend(_search_cards(tid, key))
            except Exception:
                pass
        try:
            items.extend(_myav_search_cards(key))
        except Exception:
            pass
        return {'list': _public(items), 'page': 1, 'pagecount': 1,
                'limit': len(items), 'total': len(items)}

    def playerContent(self, flag, id, vipFlags=None):
        url = _norm_id(id)
        if '$' in url:
            url = url.split('$', 1)[1]
        referer = BASE + '/'
        if '.m3u8' in url:
            try:
                referer = _zone_base('myav') + '/'
            except Exception:
                referer = BASE + '/'
        return {'parse': 0, 'playUrl': url, 'url': url,
                'header': {'User-Agent': UA, 'Referer': referer}}

    def localProxy(self, param=None):
        return [404, 'text/plain', b'', {}]

    def isVideoFormat(self, url):
        return str(url or '').split('?')[0].endswith(('.mp4', '.m3u8'))

    def manualVideoCheck(self):
        return True

    def action(self, action, params=None):
        return {'code': 0, 'msg': 'ok'}
