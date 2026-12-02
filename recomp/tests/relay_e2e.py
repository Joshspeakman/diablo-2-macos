#!/usr/bin/env python3
"""The game's side of the online relay (runtime/win32/relay.c) against the real relay (recomp/relay/d2relay.py), on
this Mac: a host with a stand-in game (relay_harness.c answers in upper case on its game port) and a joiner that
sends two games' worth of bytes through the room, then a joiner with a wrong code.

  cc -O1 -I runtime -I runtime/win32 -o /tmp/relay_harness tests/relay_harness.c runtime/win32/relay.c -pthread
  python3 tests/relay_e2e.py /tmp/relay_harness          (from recomp/)
  RELAY_E2E_ADDR=host:port python3 tests/relay_e2e.py ... (against a running relay instead, e.g. one on Edgegap)
"""
import os
import socket
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
RELAY = os.path.join(HERE, '..', 'relay', 'd2relay.py')


def free_port():
    with socket.socket() as s:
        s.bind(('127.0.0.1', 0))
        return s.getsockname()[1]


def main():
    harness = os.path.abspath(sys.argv[1])
    tmp = tempfile.mkdtemp(prefix='d2relay-e2e-')
    rp, gp, lp = free_port(), free_port(), free_port()
    remote = os.environ.get('RELAY_E2E_ADDR', '').strip()
    relay = None if remote else subprocess.Popen([sys.executable, '-u', RELAY, '--port', str(rp), '--host', '127.0.0.1'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        time.sleep(0.7)
        base = dict(os.environ, D2_RELAY=remote or f'127.0.0.1:{rp}', D2_RELAY_BUILD='0123456789abcdef')
        host = subprocess.Popen([harness, 'host', '8'], env=dict(base, D2_ROOM='host', D2_RELAY_CODE='K7QM4P', D2_RELAY_NAME='Tester',
                                                                 D2_RELAY_GAME_PORT=str(gp), D2_RELAY_STATUS=f'{tmp}/host.txt'),
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        time.sleep(1.5)
        status = open(f'{tmp}/host.txt').read()
        assert 'state=hosting' in status and 'room=K7QM4P' in status, status
        join = subprocess.run([harness, 'join'], env=dict(base, D2_ROOM='K7QM4P', D2_RELAY_LOCAL_PORT=str(lp), D2_RELAY_STATUS=f'{tmp}/join.txt'),
                              capture_output=True, text=True, timeout=30)
        print(join.stdout, end='')
        assert join.returncode == 0, join.stdout + join.stderr
        out, _ = host.communicate(timeout=20)
        assert 'bound to 127.0.0.1' in out and 'state=idle' in out, out
        wrong = subprocess.run([harness, 'join'], env=dict(base, D2_ROOM='BBBBBB', D2_RELAY_LOCAL_PORT=str(lp), D2_RELAY_STATUS=f'{tmp}/wrong.txt'),
                               capture_output=True, text=True, timeout=30)
        said = open(f'{tmp}/wrong.txt').read()
        assert wrong.returncode != 0 and 'no such room' in said, said
        print('relay e2e: OK (host bound to loopback, two joins carried both ways, a wrong room refused, the room closed with the game)')
    finally:
        if relay:
            relay.terminate()
            relay.wait(timeout=10)


if __name__ == '__main__':
    main()
