import importlib.machinery
import importlib.util
import json
import struct
from pathlib import Path
import unittest
from unittest import mock

BRIDGE = Path(__file__).parents[1] / "components/elgato-mk2/omarchy-elgato-mk2-bridge"


def load_bridge():
    loader = importlib.machinery.SourceFileLoader("elgato_mk2_bridge", str(BRIDGE))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


def server_text_frame(payload: bytes) -> bytes:
    """A server->client (unmasked) text frame, as the light would send."""
    n = len(payload)
    if n < 126:
        header = bytes([0x81, n])
    elif n < 65536:
        header = bytes([0x81, 126]) + struct.pack(">H", n)
    else:
        header = bytes([0x81, 127]) + struct.pack(">Q", n)
    return header + payload


class FakeSocket:
    """Records sent bytes; serves a scripted stream of inbound bytes."""

    def __init__(self, inbound: bytes = b""):
        self.sent = b""
        self._in = inbound

    def feed(self, data: bytes):
        self._in += data

    def sendall(self, data):
        self.sent += data

    def recv(self, n):
        chunk, self._in = self._in[:n], self._in[n:]
        return chunk

    def settimeout(self, _):
        pass

    def close(self):
        pass


class FrameCodecTests(unittest.TestCase):
    def setUp(self):
        self.bridge = load_bridge()

    def _ws(self, inbound=b""):
        ws = self.bridge._WS.__new__(self.bridge._WS)
        ws.sock = FakeSocket(inbound)
        return ws

    def test_client_frame_is_masked_and_decodable(self):
        ws = self._ws()
        payload = json.dumps({"hello": "world"}).encode()
        ws._send_text(payload)
        sent = ws.sock.sent
        self.assertEqual(sent[0], 0x81)              # FIN + text
        self.assertTrue(sent[1] & 0x80)              # mask bit set (clients must mask)
        length = sent[1] & 0x7F
        mask = sent[2:6]
        masked = sent[6:6 + length]
        decoded = bytes(b ^ mask[i % 4] for i, b in enumerate(masked))
        self.assertEqual(decoded, payload)

    def test_extended_length_header(self):
        ws = self._ws()
        ws._send_text(b"x" * 200)                    # >125 -> 2-byte extended length
        self.assertEqual(ws.sock.sent[1] & 0x7F, 126)
        self.assertEqual(struct.unpack(">H", ws.sock.sent[2:4])[0], 200)

    def test_rpc_matches_id_and_skips_notifications(self):
        ws = self._ws()
        # Feed a notification first (no id), then the real reply once we know the id.
        # Capture the id the client generates by intercepting the send.
        sent_ids = []
        orig = ws._send_text
        def capture(payload):
            sent_ids.append(json.loads(payload)["id"])
            orig(payload)
        ws._send_text = capture

        # Pre-stage: we cannot know the id before send, so feed after sending via
        # a side effect: override _recv_frame to serve crafted frames in order.
        frames = [
            (0x1, json.dumps({"jsonrpc": "2.0", "method": "notification.elgato.lights",
                              "params": {}}).encode()),
        ]
        def fake_recv():
            if frames:
                return frames.pop(0)
            rid = sent_ids[-1]
            return (0x1, json.dumps({"jsonrpc": "2.0", "id": rid,
                                     "result": {"numberOfLights": 1}}).encode())
        ws._recv_frame = fake_recv

        result = ws.rpc("get.elgato.lights")
        self.assertEqual(result, {"numberOfLights": 1})


class DiscoveryTests(unittest.TestCase):
    def setUp(self):
        self.bridge = load_bridge()

    def test_picks_the_tls_light_only(self):
        sample = "\n".join([
            # plain-HTTP light (no tls= key) must be ignored
            "=;wlp0;IPv4;Old;_elg._tcp;local;old.local;192.168.0.87;9123;\"mf=Elgato\"",
            # MK.2 advertises tls=
            "=;wlp0;IPv4;MK2;_elg._tcp;local;mk2.local;192.168.0.88;9123;\"md=...\" \"tls=CERT_1_VER_EN\"",
        ])

        class R:
            stdout = sample
        with mock.patch.object(self.bridge.subprocess, "run", lambda *a, **k: R()):
            self.assertEqual(self.bridge._browse_mk2_host(), "192.168.0.88")

    def test_env_override_skips_discovery(self):
        self.bridge.os.environ["OMARCHY_ELGATO_MK2_HOST"] = "10.0.0.9"
        try:
            self.assertEqual(self.bridge.light_host(), "10.0.0.9")
        finally:
            del self.bridge.os.environ["OMARCHY_ELGATO_MK2_HOST"]


if __name__ == "__main__":
    unittest.main()
