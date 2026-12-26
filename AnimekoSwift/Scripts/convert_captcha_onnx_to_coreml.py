#!/usr/bin/env python3
"""
Converts Animeko's bundled image captcha ONNX model (captcha-v1.0.onnx)
to an Apple Core ML package (.mlpackage) and verifies numerical parity.

Input tensor:  input  float32 [1, 1, 32, 96] (grayscale normalized to [0, 1])
Output tensor: logits float32 [1, 4, 10]     (4-digit argmax logits)

Requirements (macOS / Python 3.10+):
    pip install coremltools onnx onnxruntime numpy torch onnx2torch
"""

from pathlib import Path
import sys


def main() -> int:
    repo_root = Path(__file__).resolve().parents[2]
    onnx_path = repo_root / "AnimekoSwift" / "App" / "Resources" / "Models" / "captcha-v1.0.onnx"
    output_path = repo_root / "AnimekoSwift" / "App" / "Resources" / "Models" / "CaptchaRecognizer.mlpackage"

    if not onnx_path.exists():
        print(f"ERROR: Missing ONNX model at {onnx_path}", file=sys.stderr)
        return 1

    try:
        import coremltools as ct
        import numpy as np
        import onnxruntime as ort
        import torch
        from onnx2torch import convert as onnx_to_torch
    except ImportError as exc:
        print(
            f"Missing dependency: {exc}. Install with: "
            "pip install coremltools onnx onnxruntime numpy torch onnx2torch",
            file=sys.stderr,
        )
        return 2

    torch_model = onnx_to_torch(str(onnx_path)).eval()
    sample_input = torch.rand(1, 1, 32, 96, dtype=torch.float32)
    traced = torch.jit.trace(torch_model, sample_input)

    mlmodel = ct.convert(
        traced,
        convert_to="mlprogram",
        minimum_deployment_target=ct.target.iOS17,
        inputs=[ct.TensorType(name="input", shape=(1, 1, 32, 96), dtype=np.float32)],
        outputs=[ct.TensorType(name="logits", dtype=np.float32)],
    )
    mlmodel.save(str(output_path))
    print(f"Saved Core ML package to {output_path}")

    # Verify numerical parity against ONNX Runtime
    session = ort.InferenceSession(str(onnx_path))
    ort_out = session.run(None, {"input": sample_input.numpy()})[0]
    coreml_out = mlmodel.predict({"input": sample_input.numpy()})["logits"]
    max_diff = float(np.max(np.abs(ort_out - coreml_out)))
    print(f"Parity check max abs diff: {max_diff:.6f}")
    if max_diff > 1e-3:
        print("WARNING: Parity diff exceeds 1e-3", file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
