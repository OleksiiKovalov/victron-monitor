#!/usr/bin/env python3
"""Tuya smart-plug bridge for the Victron monitor page.

A browser cannot talk to a Tuya device itself: the local Tuya protocol is raw TCP (port 6668) with AES and the
device's local_key. This small service does it with TinyTuya and gives the page a tiny HTTP API:

    GET  /api/status            {"devices": [{"id", "name", "online", "on", "power_w", "voltage_v", ...}], ...}
    POST /api/set  {"id": "plug", "on": true}       switch a plug; answers with that plug's fresh state
    GET  /api/health            {"ok": true}

It is fully separate from Venus OS: it does not use D-Bus, MQTT or nginx, it knows nothing about the inverter
and it cannot write anything to it. It only listens on its own port (8765 by default) and talks to the plugs.

Files (on the GX: /data/tuya-bridge/):
    tuya_bridge.py   this file
    config.json      plugs: IP, device id, local_key, protocol version (the "tuya" section of config.local.json); chmod 600
    lib/             TinyTuya and pyaes, put there by deploy-tuya-bridge.ps1 (the GX has no pip)
    run.sh           keeps it running (restarts it if it exits), started from /data/rc.local

    python3 tuya_bridge.py           run the bridge
    python3 tuya_bridge.py --check   query every plug once, print the result, exit (0 = all answered);
                                     a plug that rejects the configured protocol version is tried with the others
    --config <file>                  another config file; it may also be the whole config.local.json
                                     (its "tuya" section is used), e.g. on a PC before deploying:
                                     python tuya-bridge\\tuya_bridge.py --check --config config.local.json
"""
import contextlib
import hmac
import io
import json
import logging
import logging.handlers
import os
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, HTTPServer
from socketserver import ThreadingMixIn
from urllib.parse import urlsplit

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'lib'))

VERSION = '1.0'
CONFIG = os.environ.get('TUYA_BRIDGE_CONFIG') or os.path.join(HERE, 'config.json')
DEFAULTS = {
    'listen': '0.0.0.0',
    'port': 8765,
    'poll': 5,                    # s between status polls of one plug
    'allow_origins': [],          # pages on other hosts allowed to use the API; the same host is always allowed
    'token': '',                  # if set, POST /api/set needs the header X-Token: <token>
    'log': '/var/log/tuya-bridge.log',   # /var/log is in RAM on Venus OS: no flash wear; empty = stderr
}
DEV_DEFAULTS = {
    'version': 3.3,               # Tuya protocol version: 3.1, 3.3, 3.4, 3.5 (the wizard shows it)
    'switch_dp': 1,               # data point of the relay
    'power_dp': 19, 'power_scale': 10,          # most plugs: W × 10
    'current_dp': 18, 'current_scale': 1000,    # mA
    'voltage_dp': 20, 'voltage_scale': 10,      # V × 10
    'refresh_dps': False,         # some plugs report fresh power only after an "update DPS" request
    'timeout': 3,                 # s, connect / answer timeout
    'min_switch_interval': 2,     # s, protects the relay from rapid toggling (a loop, a stuck button)
}
LOG_MAX = 200 * 1024

log = logging.getLogger('tuya-bridge')


def tinytuya():
    """Imports TinyTuya quietly: without the requests package it prints warnings about its Cloud API, unused here."""
    if 'tinytuya' not in sys.modules:
        with contextlib.redirect_stdout(io.StringIO()):
            import tinytuya as _t  # noqa: F401
    return sys.modules['tinytuya']


def load_config(path):
    with open(path, 'r', encoding='utf-8') as f:
        raw = json.load(f)
    if isinstance(raw.get('tuya'), dict):      # the whole config.local.json from the PC: only its "tuya" section
        raw = raw['tuya']
    cfg = dict(DEFAULTS)
    cfg.update({k: v for k, v in raw.items() if k != 'devices'})
    devs, seen = [], set()
    for i, d in enumerate(raw.get('devices') or []):
        dev = dict(DEV_DEFAULTS)
        dev.update(d)
        for k in ('dev_id', 'ip', 'local_key'):
            if not str(dev.get(k) or '').strip():
                raise ValueError('device #%d: "%s" is missing' % (i + 1, k))
        dev['id'] = str(dev.get('id') or 'plug%d' % (i + 1))
        dev['name'] = str(dev.get('name') or dev['id'])
        if dev['id'] in seen:
            raise ValueError('device id "%s" is used twice' % dev['id'])
        seen.add(dev['id'])
        dev['version'] = float(dev['version'])
        devs.append(dev)
    if not devs:
        raise ValueError('no devices in the config')
    cfg['devices'] = devs
    cfg['port'] = int(cfg['port'])
    cfg['poll'] = max(2.0, float(cfg['poll']))
    return cfg


def scaled(dps, dp, scale):
    if dp is None:
        return None
    v = dps.get(str(dp))
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return None
    return round(v / float(scale or 1), 3)


class Plug(object):
    """One Tuya plug: TinyTuya device + the last known state. All device I/O goes through self.io."""

    def __init__(self, conf):
        self.conf = conf
        self.id, self.name = conf['id'], conf['name']
        # a fresh TCP connection for every request (persist=False): the plug stays free for the Smart Life app
        self.dev = tinytuya().OutletDevice(
            dev_id=conf['dev_id'], address=conf['ip'], local_key=conf['local_key'], version=conf['version'],
            connection_timeout=conf['timeout'], connection_retry_limit=1, connection_retry_delay=1)
        self.io = threading.Lock()      # one request to the plug at a time
        self.st = threading.Lock()      # guards the fields below
        self.dps = {}
        self.online = False
        self.error = 'not polled yet'
        self.updated = None             # time of the last good answer
        self.last_switch = 0.0

    def _apply(self, r):
        """Takes a TinyTuya answer; returns None on success or the error text."""
        if not isinstance(r, dict):
            return 'no answer'
        if r.get('Error') or r.get('Err'):
            return '%s (%s)' % (r.get('Error') or 'error', r.get('Err') or '?')
        dps = r.get('dps')
        if not isinstance(dps, dict):
            return 'answer without data points'
        with self.st:
            self.dps.update({str(k): v for k, v in dps.items()})
        return None

    def _result(self, err):
        with self.st:
            was = self.online
            self.online = err is None
            self.error = err
            if err is None:
                self.updated = time.time()
        if was != (err is None):
            if err is None:
                log.info('%s: online', self.id)
            else:
                log.warning('%s: offline: %s', self.id, err)

    def poll(self):
        with self.io:
            try:
                if self.conf.get('refresh_dps'):
                    dp = [self.conf[k] for k in ('current_dp', 'power_dp', 'voltage_dp') if self.conf.get(k) is not None]
                    if dp:
                        self.dev.updatedps(dp)
                err = self._apply(self.dev.status())
            except Exception as e:      # TinyTuya should not raise, but a broken plug must not kill the poller
                err = 'exception: %s' % e
        self._result(err)
        return err

    def switch(self, on):
        """Returns (http_code, error or None)."""
        with self.st:
            wait = self.last_switch + float(self.conf['min_switch_interval']) - time.time()
        if wait > 0:
            return 429, 'too fast: wait %.0f s' % (wait + 0.5)
        with self.io:
            with self.st:
                self.last_switch = time.time()
            try:
                r = self.dev.set_status(bool(on), self.conf['switch_dp'])
                # some plugs answer a set with an empty ack: the poll below tells whether it worked
                err = None if r is None else self._apply(r)
            except Exception as e:
                err = 'exception: %s' % e
        # read the relay back (and power etc.: a set answer may carry only the relay)
        perr = self.poll()
        if err is None and perr is None and self.snapshot()['on'] is not bool(on):
            err = 'the plug did not confirm the new state'
        err = err or perr
        log.info('%s: switch %s by request: %s', self.id, 'on' if on else 'off', err or 'ok')
        return (200, None) if err is None else (502, err)

    def snapshot(self):
        c = self.conf
        with self.st:
            dps = dict(self.dps)
            sw = dps.get(str(c['switch_dp']))
            return {
                'id': self.id, 'name': self.name,
                'online': self.online, 'error': self.error,
                'on': sw if isinstance(sw, bool) else None,
                'power_w': scaled(dps, c.get('power_dp'), c.get('power_scale')),
                'current_a': scaled(dps, c.get('current_dp'), c.get('current_scale')),
                'voltage_v': scaled(dps, c.get('voltage_dp'), c.get('voltage_scale')),
                'updated': self.updated,
                'dps': dps,
            }


def poller(plug, period):
    while True:
        t0 = time.time()
        plug.poll()
        time.sleep(max(0.5, period - (time.time() - t0)))


class Server(ThreadingMixIn, HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def make_handler(cfg, plugs):
    by_id = {p.id: p for p in plugs}
    allow = set(cfg.get('allow_origins') or [])

    class Handler(BaseHTTPRequestHandler):
        server_version = 'tuya-bridge/' + VERSION
        sys_version = ''

        def log_message(self, fmt, *args):     # no per-request lines in the log
            log.debug('%s %s', self.address_string(), fmt % args)

        def _origin(self):
            """(allowed, origin). Browsers send Origin on cross-origin requests; curl and same-origin GETs don't."""
            o = self.headers.get('Origin')
            if o is None:
                return True, None
            if '*' in allow or o in allow:
                return True, o
            try:
                oh = (urlsplit(o).hostname or '').lower()
                hh = (urlsplit('//' + (self.headers.get('Host') or '')).hostname or '').lower()
            except ValueError:
                return False, o
            # the page served by the same machine (http://<GX>/monitor/ → http://<GX>:8765)
            return bool(oh) and oh == hh, o

        def _send(self, code, obj, origin=None):
            body = json.dumps(obj, separators=(',', ':')).encode('utf-8')
            self.send_response(code)
            self.send_header('Content-Type', 'application/json; charset=utf-8')
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Cache-Control', 'no-store')
            if origin:
                self.send_header('Access-Control-Allow-Origin', origin)
                self.send_header('Vary', 'Origin')
            self.end_headers()
            self.wfile.write(body)

        def do_OPTIONS(self):                  # CORS preflight for POST with a JSON body
            ok, origin = self._origin()
            if not ok:
                return self._send(403, {'error': 'origin not allowed'})
            self.send_response(204)
            if origin:
                self.send_header('Access-Control-Allow-Origin', origin)
                self.send_header('Vary', 'Origin')
            self.send_header('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
            self.send_header('Access-Control-Allow-Headers', 'Content-Type, X-Token')
            self.send_header('Access-Control-Allow-Private-Network', 'true')
            self.send_header('Access-Control-Max-Age', '600')
            self.send_header('Content-Length', '0')
            self.end_headers()

        def do_GET(self):
            ok, origin = self._origin()
            if not ok:
                return self._send(403, {'error': 'origin not allowed'})
            path = urlsplit(self.path).path.rstrip('/')
            if path == '/api/status':
                return self._send(200, {'version': VERSION, 'time': time.time(), 'auth': bool(cfg.get('token')),
                                        'devices': [p.snapshot() for p in plugs]}, origin)
            if path == '/api/health':
                return self._send(200, {'ok': True, 'version': VERSION}, origin)
            return self._send(404, {'error': 'not found'}, origin)

        def do_POST(self):
            ok, origin = self._origin()
            if not ok:
                return self._send(403, {'error': 'origin not allowed'})
            if urlsplit(self.path).path.rstrip('/') != '/api/set':
                return self._send(404, {'error': 'not found'}, origin)
            # a JSON body forces a CORS preflight: a foreign web page cannot switch a plug with a plain form post
            if (self.headers.get('Content-Type') or '').split(';')[0].strip().lower() != 'application/json':
                return self._send(415, {'error': 'Content-Type must be application/json'}, origin)
            tok = cfg.get('token') or ''
            if tok and not hmac.compare_digest((self.headers.get('X-Token') or '').encode(), tok.encode()):
                return self._send(401, {'error': 'wrong or missing token'}, origin)
            try:
                n = int(self.headers.get('Content-Length') or 0)
                if not 0 < n <= 1024:
                    raise ValueError('bad length')
                req = json.loads(self.rfile.read(n).decode('utf-8'))
                plug, on = by_id.get(str(req.get('id'))), req.get('on')
            except (ValueError, AttributeError):
                return self._send(400, {'error': 'body must be {"id": "...", "on": true|false}'}, origin)
            if plug is None:
                return self._send(404, {'error': 'unknown device id'}, origin)
            if not isinstance(on, bool):
                return self._send(400, {'error': '"on" must be true or false'}, origin)
            code, err = plug.switch(on)
            out = {'device': plug.snapshot()}
            if err:
                out['error'] = err
            return self._send(code, out, origin)

    return Handler


def setup_log(path):
    log.setLevel(logging.INFO)
    h = None
    if path:
        try:
            h = logging.handlers.RotatingFileHandler(path, maxBytes=LOG_MAX, backupCount=1)
        except OSError:
            h = None
    if h is None:
        h = logging.StreamHandler(sys.stderr)
    h.setFormatter(logging.Formatter('%(asctime)s %(levelname)s %(message)s'))
    log.addHandler(h)


def crypto_info():
    tinytuya()
    try:
        from tinytuya.core import crypto_helper as ch
    except ImportError:
        import tinytuya as ch
    lib = getattr(ch, 'CRYPTOLIB', '?')
    gcm = bool(getattr(getattr(ch, 'AESCipher', None), 'CRYPTOLIB_HAS_GCM', False))
    return lib, gcm


def guess_version(d, gcm):
    """The first protocol version (other than the configured one) the plug answers a status request with."""
    for v in (3.3, 3.4, 3.5, 3.1, 3.2):
        if v == d['version'] or (v >= 3.5 and not gcm):
            continue
        p = Plug(dict(d, version=v))
        if p.poll() is None:
            return v
    return None


def check(cfg):
    if hasattr(sys.stdout, 'reconfigure'):          # an SSH session may have an ASCII locale: plug names can be Cyrillic
        sys.stdout.reconfigure(errors='replace')
    lib, gcm = crypto_info()
    print('python %s, tinytuya %s, crypto: %s%s' % (sys.version.split()[0], tinytuya().__version__, lib,
                                                     ', AES-GCM ok' if gcm else ', no AES-GCM'))
    bad = 0
    for d in cfg['devices']:
        if d['version'] >= 3.5 and not gcm:
            print('%s: protocol %s needs AES-GCM; %s cannot do it. Nothing to do on the GX without '
                  'the "cryptography" or "pycryptodome" package.' % (d['id'], d['version'], lib))
            bad += 1
            continue
        p = Plug(d)
        err = p.poll()
        s = p.snapshot()
        if err:
            bad += 1
            print('%s (%s, %s, v%s): NO ANSWER: %s' % (d['id'], d['name'], d['ip'], d['version'], err))
            # 904 "Unexpected Payload" / 914 "Check device key or version": the plug is reachable, but the protocol
            # version (more often) or the key is wrong. Try the other versions: read only.
            if '(904)' in err or '(914)' in err:
                v = guess_version(d, gcm)
                if v:
                    print('    -> the plug answers with protocol %s: set "version": %s for it in the config.' % (v, v))
                else:
                    print('    -> no protocol version works: check dev_id and local_key '
                          '(the key changes when the plug is re-added in the app).')
        else:
            print('%s (%s, %s, v%s): ok, relay %s, power %s W, voltage %s V, current %s A, dps %s' % (
                d['id'], d['name'], d['ip'], d['version'],
                {True: 'ON', False: 'OFF'}.get(s['on'], '?'), s['power_w'], s['voltage_v'], s['current_a'],
                json.dumps(s['dps'], sort_keys=True)))
    return 2 if bad else 0


def main():
    if '--version' in sys.argv:
        print(VERSION)
        return 0
    path = CONFIG
    if '--config' in sys.argv:
        i = sys.argv.index('--config')
        if i + 1 >= len(sys.argv):
            print('--config needs a file name', file=sys.stderr)
            return 1
        path = sys.argv[i + 1]
    try:
        cfg = load_config(path)
    except (OSError, ValueError) as e:
        print('Config %s: %s' % (path, e), file=sys.stderr)
        return 1
    if '--check' in sys.argv:
        return check(cfg)

    setup_log(cfg.get('log'))
    threading.stack_size(512 * 1024)    # small thread stacks: a few threads, little memory
    lib, gcm = crypto_info()
    plugs = [Plug(d) for d in cfg['devices']]
    for p in plugs:
        if p.conf['version'] >= 3.5 and not gcm:
            log.error('%s: protocol %s needs AES-GCM, %s cannot do it', p.id, p.conf['version'], lib)
        t = threading.Thread(target=poller, args=(p, cfg['poll']), name='poll-' + p.id)
        t.daemon = True
        t.start()
    srv = Server((cfg['listen'], cfg['port']), make_handler(cfg, plugs))
    log.info('tuya-bridge %s on %s:%d, %d device(s), crypto %s', VERSION, cfg['listen'], cfg['port'], len(plugs), lib)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    return 0


if __name__ == '__main__':
    sys.exit(main())
