#!/usr/bin/env python3
"""Exercise the real stdio server; no editor extension or Python package needed."""
import json
import os
from pathlib import Path
import selectors
import subprocess
import sys
import time


class Client:
    def __init__(self, binary):
        self.process = subprocess.Popen([str(binary), '--stdio'], stdin=subprocess.PIPE,
                                        stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.buffer = b''
        self.selector = selectors.DefaultSelector()
        self.selector.register(self.process.stdout, selectors.EVENT_READ)

    def send(self, method, params=None, request=None, fragmented=False):
        value = dict(jsonrpc='2.0', method=method, params=params or {})
        if request is not None:
            value['id'] = request
        body = json.dumps(value, ensure_ascii=False).encode('utf-8')
        frame = f'Content-Length: {len(body)}\r\n\r\n'.encode() + body
        chunks = [frame[:7], frame[7:23], frame[23:]] if fragmented else [frame]
        for chunk in chunks:
            self.process.stdin.write(chunk)
            self.process.stdin.flush()

    def read(self):
        deadline = time.monotonic() + 10
        while True:
            if b'\r\n\r\n' in self.buffer:
                header, body = self.buffer.split(b'\r\n\r\n', 1)
                count = int(header.split(b':', 1)[1].strip())
                if len(body) >= count:
                    result = json.loads(body[:count])
                    self.buffer = body[count:]
                    return result
            if not self.selector.select(max(0, deadline - time.monotonic())):
                raise AssertionError('Timed out waiting for an interactive LSP response')
            chunk = os.read(self.process.stdout.fileno(), 4096)
            if not chunk:
                raise AssertionError('Server closed stdout unexpectedly')
            self.buffer += chunk

    def finish(self):
        self.send('shutdown', request=99)
        assert self.read()['result'] is None
        self.send('exit')
        self.process.stdin.close()
        assert self.process.wait(timeout=10) == 0
        assert not self.buffer
        assert self.process.stdout.read() == b''
        assert self.process.stderr.read() == b''
        self.selector.close()


def main(binary):
    client = Client(binary)
    try:
        client.send('initialize', {'capabilities': {'workspace': {'workspaceEdit': {'documentChanges': True}}, 'textDocument': {'codeAction': {'codeActionLiteralSupport': {'codeActionKind': {'valueSet': ['quickfix']}}}}}, 'initializationOptions': {'test': '😀'}}, request=1, fragmented=True)
        capabilities = client.read()['result']['capabilities']
        assert capabilities['positionEncoding'] == 'utf-16'
        assert capabilities['definitionProvider'] is True
        assert capabilities['completionProvider']['triggerCharacters'] == ['[']
        assert capabilities['hoverProvider']
        assert capabilities['semanticTokensProvider']['full'] is True
        assert capabilities['codeActionProvider']['codeActionKinds'] == ['quickfix']
        uri = 'untitled:markdown-smoke'
        source = '😀 [Guide][key]\r\n\r\n[key]: /guide\r\n\r\n| A | B |\r\n| --- | --- |\r\n| x |\r\n'
        client.send('textDocument/didOpen', {'textDocument': dict(uri=uri, languageId='markdown', version=1, text=source)})
        published = client.read()['params']
        assert published['version'] == 1 and len(published['diagnostics']) == 1
        client.send('textDocument/completion', dict(textDocument=dict(uri=uri), position=dict(line=0, character=13)), request=20)
        assert client.read()['result']['items'][0]['label'] == 'key'
        client.send('textDocument/hover', dict(textDocument=dict(uri=uri), position=dict(line=0, character=12)), request=21)
        assert client.read()['result']['contents']['kind'] == 'plaintext'
        client.send('textDocument/semanticTokens/full', dict(textDocument=dict(uri=uri)), request=22)
        assert client.read()['result']['data']
        client.send('$/cancelRequest', dict(id='unknown'))
        client.send('textDocument/definition', dict(textDocument=dict(uri=uri), position=dict(line=0, character=5)), request=2)
        assert client.read()['result'] == dict(uri=uri, range=dict(start=dict(line=2, character=1), end=dict(line=2, character=4)))
        client.send('textDocument/codeAction', dict(textDocument=dict(uri=uri),
                    range=dict(start=dict(line=6, character=0), end=dict(line=6, character=5)),
                    context=dict(diagnostics=published['diagnostics'])), request=3)
        action = client.read()['result'][0]
        change = action['edit']['documentChanges'][0]
        assert change['textDocument'] == dict(uri=uri, version=1)
        assert change['edits'][0]['newText'] == '  |'
        client.send('textDocument/didChange', dict(textDocument=dict(uri=uri, version=2), contentChanges=[dict(range=change['edits'][0]['range'], text=change['edits'][0]['newText'])]))
        assert client.read()['params']['diagnostics'] == []
        # Cached actions now carry the wrong version. Standard LSP clients must
        # reject that WorkspaceEdit rather than insert at a stale source offset.
        assert change['textDocument']['version'] != 2
        client.send('textDocument/didChange', dict(textDocument=dict(uri=uri, version=1), contentChanges=[dict(text='bad')]))
        rejected = client.read()
        assert rejected['method'] == 'window/logMessage' and 'id' not in rejected
        client.send('textDocument/didChange', dict(textDocument=dict(uri=uri, version=3), contentChanges=[dict(range=dict(start=dict(line=2, character=1), end=dict(line=2, character=4)), text='other')]))
        assert 'Unresolved reference' in client.read()['params']['diagnostics'][0]['message']
        client.send('textDocument/definition', dict(textDocument=dict(uri=uri), position=dict(line=0, character=5)), request=4)
        assert client.read()['result'] is None
        client.send('textDocument/didChange', dict(textDocument=dict(uri=uri, version=4), contentChanges=[
            dict(range=dict(start=dict(line=0, character=0), end=dict(line=0, character=0)), text='X'),
            dict(range=dict(start=dict(line=0, character=2), end=dict(line=0, character=2)), text='invalid')]))
        assert client.read()['method'] == 'window/logMessage'
        # The invalid batch did not consume version 4 or shift the first line.
        client.send('textDocument/didChange', dict(textDocument=dict(uri=uri, version=4), contentChanges=[dict(range=dict(start=dict(line=0, character=11), end=dict(line=0, character=14)), text='other')]))
        assert client.read()['params']['diagnostics'] == []
        client.send('textDocument/definition', dict(textDocument=dict(uri=uri), position=dict(line=0, character=5)), request=5)
        assert client.read()['result']['range']['end'] == dict(line=2, character=6)
        client.send('textDocument/references', dict(textDocument=dict(uri=uri), position=dict(line=0, character=5),
                    context=dict(includeDeclaration=True)), request=5)
        assert len(client.read()['result']) == 2
        client.send('textDocument/prepareRename', dict(textDocument=dict(uri=uri), position=dict(line=0, character=5)), request=6)
        assert client.read()['result']['placeholder'] == 'other'
        client.send('textDocument/rename', dict(textDocument=dict(uri=uri), position=dict(line=0, character=5), newName='new-label'), request=7)
        renamed = client.read()['result']['documentChanges'][0]
        assert renamed['textDocument'] == dict(uri=uri, version=4)
        ordered = sorted(renamed['edits'], key=lambda e: (e['range']['start']['line'], e['range']['start']['character']), reverse=True)
        client.send('textDocument/didChange', dict(textDocument=dict(uri=uri, version=5), contentChanges=[dict(range=e['range'], text=e['newText']) for e in ordered]))
        assert client.read()['params']['diagnostics'] == []
        client.send('textDocument/prepareRename', dict(textDocument=dict(uri=uri), position=dict(line=0, character=5)), request=8)
        assert client.read()['result']['placeholder'] == 'new-label'
        client.send('textDocument/didClose', dict(textDocument=dict(uri=uri)))
        assert client.read()['params']['diagnostics'] == []
        client.finish()
    finally:
        if client.process.poll() is None:
            client.process.kill()
            client.process.wait()
    broken = subprocess.run([str(binary), '--stdio'], input=b'Content-Length: 50\r\n\r\n{', capture_output=True, timeout=10)
    assert broken.returncode == 1 and broken.stdout == b'' and broken.stderr
    print('Passed real-pipe Markdown LSP: UTF-8 framing, UTF-16 edits, definitions, completion, hover, semantic tokens, diagnostics, versioned fixes, atomic rejection, close and shutdown')


if __name__ == '__main__':
    main(Path(sys.argv[1]).resolve())
