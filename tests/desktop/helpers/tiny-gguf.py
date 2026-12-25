# Writes a language model that llama.cpp loads in milliseconds, for
# tests/desktop/ask-server.nix:
#
#   python3 tiny-gguf.py FILE
#
# One layer of random weights over single bytes, as GGUF version 3. What it says
# has no meaning; the server around it is what is tested.
import random
import struct
import sys

random.seed(1)
WIDTH, HIDDEN, HEADS = 32, 64, 2
UINT32, INT32, FLOAT32, STRING, ARRAY = 4, 5, 6, 8, 9
UNKNOWN, CONTROL, BYTE = 2, 3, 6

tokens = [("<unk>", UNKNOWN), ("<s>", CONTROL), ("</s>", CONTROL)]
tokens += [(f"<0x{i:02X}>", BYTE) for i in range(256)]


def text(value):
    data = value.encode()
    return struct.pack("<Q", len(data)) + data


def entry(key, kind, data):
    return text(key) + struct.pack("<I", kind) + data


def array(kind, items):
    return struct.pack("<IQ", kind, len(items)) + b"".join(items)


def u32(value):
    return struct.pack("<I", value)


def f32(value):
    return struct.pack("<f", value)


def padded(data):
    return data + b"\0" * (-len(data) % 32)


metadata = [
    entry("general.architecture", STRING, text("llama")),
    entry("llama.context_length", UINT32, u32(2048)),
    entry("llama.embedding_length", UINT32, u32(WIDTH)),
    entry("llama.block_count", UINT32, u32(1)),
    entry("llama.feed_forward_length", UINT32, u32(HIDDEN)),
    entry("llama.attention.head_count", UINT32, u32(HEADS)),
    entry("llama.attention.layer_norm_rms_epsilon", FLOAT32, f32(1e-5)),
    entry("tokenizer.ggml.model", STRING, text("llama")),
    entry("tokenizer.ggml.tokens", ARRAY, array(STRING, [text(t) for t, _ in tokens])),
    entry("tokenizer.ggml.scores", ARRAY, array(FLOAT32, [f32(0)] * len(tokens))),
    entry("tokenizer.ggml.token_type", ARRAY, array(INT32, [u32(k) for _, k in tokens])),
    entry("tokenizer.ggml.unknown_token_id", UINT32, u32(0)),
    entry("tokenizer.ggml.bos_token_id", UINT32, u32(1)),
    entry("tokenizer.ggml.eos_token_id", UINT32, u32(2)),
    entry(
        "tokenizer.chat_template",
        STRING,
        text("{% for message in messages %}{{ message['content'] }}{% endfor %}"),
    ),
]

shapes = {
    "token_embd": [WIDTH, len(tokens)],
    "output_norm": [WIDTH],
    "output": [WIDTH, len(tokens)],
    "blk.0.attn_norm": [WIDTH],
    "blk.0.attn_q": [WIDTH, WIDTH],
    "blk.0.attn_k": [WIDTH, WIDTH],
    "blk.0.attn_v": [WIDTH, WIDTH],
    "blk.0.attn_output": [WIDTH, WIDTH],
    "blk.0.ffn_norm": [WIDTH],
    "blk.0.ffn_gate": [WIDTH, HIDDEN],
    "blk.0.ffn_down": [HIDDEN, WIDTH],
    "blk.0.ffn_up": [WIDTH, HIDDEN],
}

tensors, weights = b"", b""
for name, shape in shapes.items():
    size = shape[0] * (shape[1] if len(shape) > 1 else 1)
    tensors += text(name + ".weight") + u32(len(shape))
    tensors += b"".join(struct.pack("<Q", n) for n in shape)
    tensors += struct.pack("<IQ", 0, len(weights))  # type 0 is a 32-bit float
    weights += padded(b"".join(f32(random.gauss(0, 0.1)) for _ in range(size)))

head = b"GGUF" + struct.pack("<IQQ", 3, len(shapes), len(metadata))
with open(sys.argv[1], "wb") as file:
    file.write(padded(head + b"".join(metadata) + tensors) + weights)
