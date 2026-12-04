package core

// js_webcrypto.go — goja 运行时的 WebCrypto 子集垫片（2026-12-03）。
//
// 目标：让依赖 crypto.subtle 的 quickjs 插件脚本（黄果 dx150-edge-v1：
// ECDH P-256 → HKDF → AES-GCM 加密握手）能在 App 的 goja 引擎运行。
//
// 设计（为可编译性优先）：
//   Go 侧只暴露 6 个纯计算同步函数（base64 字符串进出），装在 __wcSync：
//     genKeyPair() -> {pub, priv}            ECDH P-256
//     deriveShared(privB64, pubB64) -> b64   ECDH 共享密钥
//     hkdf(baseB64, saltB64, infoB64, bytes) -> b64
//     aesGcmEncrypt(keyB64, ivB64, aadB64, ptB64) -> b64
//     aesGcmDecrypt(keyB64, ivB64, aadB64, ctB64) -> b64
//     randomBytes(n) -> b64
//   JS 侧 prelude 用 Uint8Array/ArrayBuffer + Promise 包装成标准
//   crypto.subtle / TextEncoder / TextDecoder / crypto.getRandomValues。
//
// 所有参数用 base64 字符串，避免依赖 goja 的 ArrayBuffer API（降低编译/运行风险）。

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"

	"github.com/dop251/goja"
	"golang.org/x/crypto/hkdf"
)

func wcB64(b []byte) string      { return base64.StdEncoding.EncodeToString(b) }
func wcUnb64(s string) []byte    { b, _ := base64.StdEncoding.DecodeString(s); return b }

// readFullN 读满 n 字节（hkdf.Reader）。
func readFullN(src interface{ Read([]byte) (int, error) }, buf []byte) error {
	total := 0
	for total < len(buf) {
		n, err := src.Read(buf[total:])
		total += n
		if err != nil {
			return err
		}
	}
	return nil
}

// installWebCrypto 注册 __wcSync 同步原语，返回需前置执行的 JS prelude。
func installWebCrypto(rt *goja.Runtime) string {
	wc := rt.NewObject()

	// ECDH P-256 密钥对生成。返回 base64 的 pub/priv（priv 用 P-256 标量字节）。
	_ = wc.Set("genKeyPair", func(call goja.FunctionCall) goja.Value {
		priv, err := ecdh.P256().GenerateKey(rand.Reader)
		if err != nil {
			return goja.Undefined()
		}
		out := rt.NewObject()
		_ = out.Set("pub", wcB64(priv.PublicKey().Bytes()))
		_ = out.Set("priv", wcB64(priv.Bytes()))
		return out
	})

	// ECDH 共享密钥：privB64(私钥标量) + peerPubB64(对方公钥) -> shared b64
	_ = wc.Set("deriveShared", func(call goja.FunctionCall) goja.Value {
		if len(call.Arguments) < 2 {
			return goja.Undefined()
		}
		privRaw := wcUnb64(jsValueString(call.Arguments[0]))
		pubRaw := wcUnb64(jsValueString(call.Arguments[1]))
		priv, err := ecdh.P256().NewPrivateKey(privRaw)
		if err != nil {
			return goja.Undefined()
		}
		peer, err := ecdh.P256().NewPublicKey(pubRaw)
		if err != nil {
			return goja.Undefined()
		}
		shared, err := priv.ECDH(peer)
		if err != nil {
			return goja.Undefined()
		}
		return rt.ToValue(wcB64(shared))
	})

	// HKDF-SHA256 派生。
	_ = wc.Set("hkdf", func(call goja.FunctionCall) goja.Value {
		if len(call.Arguments) < 4 {
			return goja.Undefined()
		}
		base := wcUnb64(jsValueString(call.Arguments[0]))
		salt := wcUnb64(jsValueString(call.Arguments[1]))
		info := wcUnb64(jsValueString(call.Arguments[2]))
		n := int(call.Arguments[3].ToInteger())
		if n <= 0 || n > 1024 {
			return goja.Undefined()
		}
		out := make([]byte, n)
		r := hkdf.New(sha256.New, base, salt, info)
		if err := readFullN(r, out); err != nil {
			return goja.Undefined()
		}
		return rt.ToValue(wcB64(out))
	})

	encryptDecrypt := func(decrypt bool) func(goja.FunctionCall) goja.Value {
		return func(call goja.FunctionCall) goja.Value {
			if len(call.Arguments) < 4 {
				return goja.Undefined()
			}
			key := wcUnb64(jsValueString(call.Arguments[0]))
			iv := wcUnb64(jsValueString(call.Arguments[1]))
			aad := wcUnb64(jsValueString(call.Arguments[2]))
			data := wcUnb64(jsValueString(call.Arguments[3]))
			block, err := aes.NewCipher(key)
			if err != nil {
				return goja.Undefined()
			}
			gcm, err := cipher.NewGCM(block)
			if err != nil {
				return goja.Undefined()
			}
			var out []byte
			if decrypt {
				out, err = gcm.Open(nil, iv, data, aad)
			} else {
				out = gcm.Seal(nil, iv, data, aad)
			}
			if err != nil {
				return goja.Undefined()
			}
			return rt.ToValue(wcB64(out))
		}
	}
	_ = wc.Set("aesGcmEncrypt", func(call goja.FunctionCall) goja.Value { return encryptDecrypt(false)(call) })
	_ = wc.Set("aesGcmDecrypt", func(call goja.FunctionCall) goja.Value { return encryptDecrypt(true)(call) })

	_ = wc.Set("randomBytes", func(call goja.FunctionCall) goja.Value {
		n := 32
		if len(call.Arguments) > 0 {
			n = int(call.Arguments[0].ToInteger())
		}
		if n <= 0 || n > 65536 {
			return goja.Undefined()
		}
		buf := make([]byte, n)
		if _, err := rand.Read(buf); err != nil {
			return goja.Undefined()
		}
		return rt.ToValue(wcB64(buf))
	})

	_ = rt.Set("__wcSync", wc)
	return wcPrelude
}

// wcPrelude 把 __wcSync 的 base64 接口包装成标准 WebCrypto 风格：
// Uint8Array/ArrayBuffer ↔ base64、CryptoKey 对象、Promise 化的 subtle 方法。
const wcPrelude = `
(function(){
  if (globalThis.__wcPreludeInstalled) return;
  globalThis.__wcPreludeInstalled = true;

  // 纯 JS base64 编码（不依赖 goja 的 btoa）
  var _b64enc='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function b64encode(bytes){
    var out='', i=0, len=bytes.length;
    for (; i+2<len; i+=3){
      var n=(bytes[i]<<16)|(bytes[i+1]<<8)|bytes[i+2];
      out+=_b64enc.charAt((n>>18)&63)+_b64enc.charAt((n>>12)&63)+_b64enc.charAt((n>>6)&63)+_b64enc.charAt(n&63);
    }
    if (i<len){
      var n2=bytes[i]<<16;
      out+=_b64enc.charAt((n2>>18)&63)+_b64enc.charAt((n2>>12)&63);
      if (i+1<len){ n2|=bytes[i+1]<<8; out+=_b64enc.charAt((n2>>6)&63); }
      else out+='=';
      out+='=';
    }
    return out;
  }
  // 纯 JS base64 解码（不依赖 goja 的 atob，避免 padding/字符差异丢字节）
  var _b64chars='ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function b64decode(s){
    s = String(s || '').replace(/[-_]/g,function(c){return c==='-'?'+':'/';}).replace(/=+$/,'');
    var out=[], buf=0, bits=0;
    for (var i=0;i<s.length;i++){
      var v=_b64chars.indexOf(s.charAt(i));
      if (v<0) continue;
      buf=(buf<<6)|v; bits+=6;
      if (bits>=8){ bits-=8; out.push((buf>>bits)&0xff); }
    }
    var a=new Uint8Array(out.length);
    for (var j=0;j<out.length;j++) a[j]=out[j];
    return a;
  }
  function toBuf(x){
    if (x instanceof ArrayBuffer) return x;
    if (ArrayBuffer.isView(x)) return x.buffer.slice(x.byteOffset, x.byteOffset+x.byteLength);
    if (typeof x==='string') return b64decode(x).buffer;
    return new ArrayBuffer(0);
  }
  function toBytes(x){ return new Uint8Array(toBuf(x)); }
  function ab(b64){ return b64decode(b64).buffer; }

  // TextEncoder/TextDecoder（goja 环境可能缺失）
  if (typeof TextEncoder==='undefined'){
    globalThis.TextEncoder=function(){
      this.encode=function(str){
        var raw=unescape(encodeURIComponent(String(str||'')));
        var a=new Uint8Array(raw.length);
        for(var i=0;i<raw.length;i++) a[i]=raw.charCodeAt(i);
        return a;
      };
    };
  }
  if (typeof TextDecoder==='undefined'){
    globalThis.TextDecoder=function(){
      this.decode=function(buf){
        var a=new Uint8Array(toBuf(buf)); var s='';
        for(var i=0;i<a.length;i++) s+=String.fromCharCode(a[i]);
        try { return decodeURIComponent(escape(s)); } catch(e){ return s; }
      };
    };
  }

  function Key(type, rawB64, usages, alg){
    this.type=type; this.__raw=rawB64; this.usages=usages||[]; this.algorithm=alg||{};
    this.extractable=true;
  }
  function P(fn){ try { return Promise.resolve(fn()); } catch(e){ return Promise.reject(e); } }
  function need(cond,msg){ if(!cond) throw new Error(msg); }

  var subtle = {
    generateKey: function(alg, extractable, usages){
      return P(function(){
        need(alg && (alg.name==='ECDH'), '仅支持 ECDH generateKey');
        var kp = __wcSync.genKeyPair();
        need(kp, 'generateKey 失败');
        return {publicKey: new Key('public', kp.pub, [], alg), privateKey: new Key('private', kp.priv, usages||['deriveBits'], alg)};
      });
    },
    exportKey: function(format, key){
      return P(function(){
        need(format==='raw','仅支持 raw exportKey');
        need(key && key.__raw,'无效 CryptoKey');
        return ab(key.__raw);
      });
    },
    importKey: function(format, keyData, alg, extractable, usages){
      return P(function(){
        need(format==='raw','仅支持 raw importKey');
        var b64=b64encode(toBytes(keyData));
        var a=(alg&&alg.name||'').toUpperCase();
        var t = a==='ECDH' ? 'public' : (a==='HKDF' ? 'secret' : (a==='AES-GCM' ? 'secret' : 'secret'));
        return new Key(t, b64, usages||[], alg||{});
      });
    },
    deriveBits: function(params, privKey, length){
      return P(function(){
        need(privKey && privKey.type==='private','deriveBits 需要私钥');
        var peer = params && params.public;
        need(peer && peer.__raw,'deriveBits 缺少 public');
        var shared = __wcSync.deriveShared(privKey.__raw, peer.__raw);
        need(shared,'deriveBits 失败');
        // ECDH P-256 输出 32 字节；按 length 截断/扩展
        var bytes = b64decode(shared);
        var want = Math.ceil((length||256)/8);
        if (bytes.length < want) return ab(shared);
        return bytes.slice(0,want).buffer;
      });
    },
    deriveKey: function(params, baseKey, derivedAlg, extractable, usages){
      return P(function(){
        need(params && params.name==='HKDF','仅支持 HKDF deriveKey');
        var saltB64 = b64encode(toBytes(params.salt));
        var infoB64 = b64encode(toBytes(params.info));
        var out = __wcSync.hkdf(baseKey.__raw, saltB64, infoB64, Math.ceil((derivedAlg.length||256)/8));
        need(out,'deriveKey 失败');
        return new Key('secret', out, usages||['encrypt','decrypt'], derivedAlg||{});
      });
    },
    encrypt: function(params, key, data){
      return P(function(){
        need(key,'encrypt 缺少 key');
        var ivB64=b64encode(toBytes(params.iv));
        var aadB64=b64encode(toBytes(params.additionalData||new ArrayBuffer(0)));
        var ptB64=b64encode(toBytes(data));
        var out=__wcSync.aesGcmEncrypt(key.__raw, ivB64, aadB64, ptB64);
        need(out,'encrypt 失败');
        return ab(out);
      });
    },
    decrypt: function(params, key, data){
      return P(function(){
        need(key,'decrypt 缺少 key');
        var ivB64=b64encode(toBytes(params.iv));
        var aadB64=b64encode(toBytes(params.additionalData||new ArrayBuffer(0)));
        var ctB64=b64encode(toBytes(data));
        var out=__wcSync.aesGcmDecrypt(key.__raw, ivB64, aadB64, ctB64);
        need(out,'decrypt 失败（密钥/IV/AAD 不匹配）');
        return ab(out);
      });
    }
  };

  // 同步版接口：脚本工作台的 spider 函数是同步调用的，不能 await。
  // 这里提供与 subtle 同语义但直接返回值的 subtleSync，供自写蜘蛛使用。
  var subtleSync = {
    generateKey: function(alg, extractable, usages){
      need(alg && (alg.name==='ECDH'), '仅支持 ECDH generateKey');
      var kp = __wcSync.genKeyPair();
      need(kp, 'generateKey 失败');
      return {publicKey: new Key('public', kp.pub, [], alg), privateKey: new Key('private', kp.priv, usages||['deriveBits'], alg)};
    },
    exportKey: function(format, key){
      need(format==='raw' && key && key.__raw, 'exportKey 参数错误');
      return ab(key.__raw);
    },
    importKey: function(format, keyData, alg, extractable, usages){
      var b64=b64encode(toBytes(keyData));
      var a=(alg&&alg.name||'').toUpperCase();
      var t = a==='ECDH' ? 'public' : 'secret';
      return new Key(t, b64, usages||[], alg||{});
    },
    deriveBits: function(params, privKey, length){
      need(privKey && privKey.type==='private' && params && params.public, 'deriveBits 参数错误');
      var shared = __wcSync.deriveShared(privKey.__raw, params.public.__raw);
      need(shared, 'deriveBits 失败');
      var want = Math.ceil((length||256)/8);
      var bytes = b64decode(shared);
      return bytes.length < want ? ab(shared) : bytes.slice(0,want).buffer;
    },
    deriveKey: function(params, baseKey, derivedAlg, extractable, usages){
      need(params && params.name==='HKDF', '仅支持 HKDF deriveKey');
      var saltB64 = b64encode(toBytes(params.salt));
      var infoB64 = b64encode(toBytes(params.info));
      var out = __wcSync.hkdf(baseKey.__raw, saltB64, infoB64, Math.ceil((derivedAlg.length||256)/8));
      need(out, 'deriveKey 失败');
      return new Key('secret', out, usages||['encrypt','decrypt'], derivedAlg||{});
    },
    encrypt: function(params, key, data){
      var ivB64=b64encode(toBytes(params.iv));
      var aadB64=b64encode(toBytes(params.additionalData||new ArrayBuffer(0)));
      var ptB64=b64encode(toBytes(data));
      var out=__wcSync.aesGcmEncrypt(key.__raw, ivB64, aadB64, ptB64);
      need(out,'encrypt 失败'); return ab(out);
    },
    decrypt: function(params, key, data){
      var ivB64=b64encode(toBytes(params.iv));
      var aadB64=b64encode(toBytes(params.additionalData||new ArrayBuffer(0)));
      var ctB64=b64encode(toBytes(data));
      var out=__wcSync.aesGcmDecrypt(key.__raw, ivB64, aadB64, ctB64);
      need(out,'decrypt 失败'); return ab(out);
    }
  };

  var cryptoObj = globalThis.crypto || {};
  cryptoObj.subtle = subtle;
  cryptoObj.subtleSync = subtleSync;
  cryptoObj.getRandomValues = function(arr){
    var n = arr && arr.length ? arr.length : 0;
    var b = b64decode(__wcSync.randomBytes(n));
    for (var i=0;i<n;i++) arr[i]=b[i];
    return arr;
  };
  globalThis.crypto = cryptoObj;
})();
`
