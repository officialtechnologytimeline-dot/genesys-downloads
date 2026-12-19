#!/usr/bin/env python3
# Talks to the page inside the test build of GENESYS CINEMA (WebView debugging is on only in the test build).
# Usage: cdp.py "<javascript expression>" [--gesture]   -> prints the result as JSON
import json, sys, urllib.request
import websocket
targets = json.load(urllib.request.urlopen('http://127.0.0.1:9222/json', timeout=10))
page = [t for t in targets if t.get('type') == 'page'] or targets
ws = websocket.create_connection(page[0]['webSocketDebuggerUrl'], timeout=60, suppress_origin=True)
ws.send(json.dumps({'id': 1, 'method': 'Runtime.evaluate', 'params': {'expression': sys.argv[1], 'awaitPromise': True, 'returnByValue': True, 'userGesture': '--gesture' in sys.argv}}))
while True:
    m = json.loads(ws.recv())
    if m.get('id') == 1: break
r = m.get('result', {})
if 'exceptionDetails' in r: print('ERRORE-JS', json.dumps(r['exceptionDetails'].get('exception', {}).get('description', ''))[:400]); sys.exit(1)
print(json.dumps(r.get('result', {}).get('value')))
