#!/usr/bin/env python3
import argparse, json, os

CHINESE_VOCAB = {0: "你", 1: "好", 2: "息", 3: "壤"}

def clamp_q(val, bits):
    lo = -(1 << (bits - 1))
    hi = (1 << (bits - 1)) - 1
    return max(lo, min(hi, val))

def gelu_q(x):
    if x <= 0:
        return 0
    return x

def whisper_golden(pcm_16, weights_4x4, quant_bits=8):
    # Stage 1: 4-band fixed-point STFT/Mel energy (sum of |x| per 4-sample band >> 2)
    mel = []
    for b in range(4):
        s = sum(abs(pcm_16[b * 4 + k]) for k in range(4)) >> 2
        mel.append(clamp_q(s, 8))
    # Stage 2: 4x4 Transformer projection + GELU + argmax over 4 Chinese tokens
    logits = []
    for tok in range(4):
        acc = 0
        for j in range(4):
            w = clamp_q(weights_4x4[tok][j], quant_bits)
            acc += mel[j] * w
        logits.append(clamp_q(gelu_q(acc >> 2), 8))
    best_tok = max(range(4), key=lambda t: logits[t])
    return mel, logits, best_tok

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--bits", type=int, default=8, choices=[4, 8])
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)

    pcm_frames = [
        [16, -20, 14, -18,  4, -6, 5, -5,   8, -8, 6, -6,    10, -12, 8, -10], # -> tok 0 "你"
        [ 4, -4,  6, -6,   24, -22, 20, -18, 6, -4, 4, -6,    8, -6, 6, -4],  # -> tok 1 "好"
        [ 6, -4,  4, -6,    8, -6, 6, -4,  26, -24, 22, -20,  6, -4, 4, -4],  # -> tok 2 "息"
        [ 4, -6,  6, -4,    6, -4, 4, -6,   8, -6, 4, -6,   28, -26, 24, -22] # -> tok 3 "壤"
    ]
    weights = [
        [4, 0, 1, 0],
        [0, 4, 0, 1],
        [1, 0, 4, 0],
        [0, 1, 0, 4],
    ]
    if args.bits == 4:
        weights = [[clamp_q(w, 4) for w in r] for r in weights]

    decoded = []
    with open(os.path.join(args.out, "pcm.hex"), "w") as fpcm,          open(os.path.join(args.out, "golden.hex"), "w") as fgld:
        for fr in pcm_frames:
            for s in fr:
                fpcm.write(f"{s & 0xff:02x}\n")
            mel, logits, tok = whisper_golden(fr, weights, args.bits)
            decoded.append(CHINESE_VOCAB[tok])
            for lg in logits:
                fgld.write(f"{lg & 0xff:02x}\n")

    with open(os.path.join(args.out, "weights.hex"), "w") as fw:
        for row in weights:
            for w in row:
                fw.write(f"{w & 0xff:02x}\n")

    text = "".join(decoded)
    assert text == "你好息壤", f"unexpected decode: {text}"
    with open(os.path.join(args.out, "transcript.json"), "w", encoding="utf-8") as ft:
        json.dump({"text": text, "bits": args.bits}, ft, ensure_ascii=False, indent=2)
    print(f"WHISPER_GOLDEN bits={args.bits} text={text}")

if __name__ == "__main__":
    main()
