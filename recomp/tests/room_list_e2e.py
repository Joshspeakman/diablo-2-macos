#!/usr/bin/env python3
"""Find a Game and room passwords, end to end on this Mac: the relay (recomp/relay/d2relay.py), host copies of the
game's relay side (tests/relay_harness.c) hosting a public room, a public room with a password and a private room,
the launch window's own room list (DS_LAUNCHER_ROOMS: what Find a Game would show), and joiners with no password, a
wrong one and the right one.

  cc -O1 -I runtime -I runtime/win32 -o /tmp/relay_harness tests/relay_harness.c runtime/win32/relay.c -pthread
  python3 tests/room_list_e2e.py /tmp/relay_harness --app work/full/app/Diablo2Native --exe work/Game.exe --game <Diablo II folder>
  (RELAY_E2E_ADDR=host:port: against a relay already running instead)
"""
import argparse, hashlib, os, plistlib, socket, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
ap = argparse.ArgumentParser()
ap.add_argument('harness'); ap.add_argument('--app', required=True); ap.add_argument('--exe', required=True); ap.add_argument('--game', required=True)
a = ap.parse_args()


def free():
    with socket.socket() as s:
        s.bind(('127.0.0.1', 0)); return s.getsockname()[1]


def pw_hash(pw):
    return hashlib.sha256(('room:' + pw).encode()).hexdigest()[:16]


def launcher_rooms(data, relay):
    with open(os.path.join(data, 'launcher.plist'), 'wb') as f:
        plistlib.dump({'mp': 'relay', 'multiplayer': 'relay', 'online': 'relay', 'relay_addr': relay, 'relay_role': 'join'}, f)
    r = subprocess.run([a.app, '--exe', a.exe, '--game', a.game, '--data', data], env=dict(os.environ, DS_LAUNCHER_ROOMS='1'),
                       capture_output=True, text=True, timeout=60)
    return [l for l in r.stdout.splitlines() if l.startswith('launcher: room ')]


def launcher_join_env(data, relay, code, pass_hash):
    """The launch window's Play for a code typed by hand and its Password row (DS_LAUNCHER_DRYRUN): the variables it
    gives the game."""
    with open(os.path.join(data, 'launcher.plist'), 'wb') as f:
        plistlib.dump({'online': 'relay', 'multiplayer': 'relay', 'relay_addr': relay, 'relay_role': 'join', 'join_code': code, 'join_pass': pass_hash}, f)
    r = subprocess.run([a.app, '--exe', a.exe, '--game', a.game, '--data', data], env=dict(os.environ, DS_LAUNCHER_PLAY='1', DS_LAUNCHER_DRYRUN='1'),
                       capture_output=True, text=True, timeout=60)
    return dict(l[len('launcher: '):].split('=', 1) for l in r.stdout.splitlines() if l.startswith('launcher: D2_'))


def main():
    h = os.path.abspath(a.harness); tmp = tempfile.mkdtemp(prefix='room-list-e2e-'); rp = free()
    remote = os.environ.get('RELAY_E2E_ADDR', '').strip()
    relay = None if remote else subprocess.Popen([sys.executable, '-u', os.path.join(HERE, '..', 'relay', 'd2relay.py'), '--port', str(rp), '--host', '127.0.0.1'],
                                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    addr = remote or f'127.0.0.1:{rp}'
    procs = []
    try:
        time.sleep(0.7)
        build = hashlib.sha256(open(os.path.join(a.game, 'Game.exe'), 'rb').read()).hexdigest()[:16]   # what the launcher reports
        base = dict(os.environ, D2_RELAY=addr, D2_RELAY_BUILD=build)
        for k, (code, name, extra) in enumerate([('K7QM4P', 'Open Cows', {'D2_RELAY_PUBLIC': '1'}),
                                                 ('TMV4Q2', 'Locked Cows', {'D2_RELAY_PUBLIC': '1', 'D2_RELAY_PASS': pw_hash('hunter2')}),
                                                 ('QMX7KD', 'Hidden Cows', {})]):
            procs.append(subprocess.Popen([h, 'host', '25'], env=dict(base, D2_ROOM='host', D2_RELAY_CODE=code, D2_RELAY_NAME=name,
                                                                       D2_RELAY_GAME_PORT=str(free()), D2_RELAY_STATUS=f'{tmp}/host{k}.txt', **extra),
                                          stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT))
        time.sleep(1.5)
        data = os.path.join(tmp, 'data'); os.makedirs(data)
        listed = launcher_rooms(data, addr)
        print('\n'.join(listed))
        assert len(listed) == 2, listed
        assert any('K7QM4P 1/8 locked=0 Open Cows' in l for l in listed) and any('TMV4Q2 1/8 locked=1 Locked Cows' in l for l in listed), listed

        def join(tag, pw):
            env = dict(base, D2_ROOM='TMV4Q2', D2_RELAY_LOCAL_PORT=str(free()), D2_RELAY_STATUS=f'{tmp}/{tag}.txt')
            if pw is not None: env['D2_RELAY_PASS'] = pw_hash(pw)
            r = subprocess.run([h, 'join'], env=env, capture_output=True, text=True, timeout=40)
            return r.returncode, open(f'{tmp}/{tag}.txt').read() if os.path.exists(f'{tmp}/{tag}.txt') else ''
        for tag, pw in (('nopw', None), ('wrongpw', 'hunter3')):
            rc, st = join(tag, pw); assert rc != 0 and 'wrong password' in st, (tag, rc, st)
        rc, st = join('rightpw', 'hunter2'); assert rc == 0, (rc, st)
        # a code typed by hand and the Password row: the launcher hands the game the hash it checks
        os.makedirs(os.path.join(tmp, 'data2'), exist_ok=True)
        given = launcher_join_env(os.path.join(tmp, 'data2'), addr, 'TMV-4Q2', pw_hash('hunter2'))
        assert given.get('D2_ROOM') == 'TMV4Q2' and given.get('D2_RELAY_PASS') == pw_hash('hunter2'), given
        print('room list e2e: OK (public rooms listed by the launch window, a private one not; a room with a password refuses no password and a wrong one, takes the right one; a typed code with the Password row hands the game the hash)')
    finally:
        for p in procs: p.terminate()
        if relay: relay.terminate(); relay.wait(timeout=10)


if __name__ == '__main__':
    main()
