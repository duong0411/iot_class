"""Chuyển YuNet và IR50 (ONNX int8 QDQ) sang ncnn.

    python tools/face_models/convert.py --ir50 sface_ir50_e256_b160000_int8.onnx --yunet yunet.onnx \
        --ncnn2int8 <ncnn-windows>/x64/bin/ncnn2int8.exe --work <thư mục tạm>

IR50: ncnn không đọc trực tiếp QDQ, nên bỏ các cặp Quantize/Dequantize, trả trọng số
về float, rồi lượng tử lại bằng đúng thang đo đã hiệu chỉnh trong file ONNX gốc.
Không cần dữ liệu hiệu chỉnh mới. Model này nhận RGB đã chuẩn hoá (x - 127.5) / 127.5;
face_engine.cpp làm bước đó. Cần: pip install onnx pnnx numpy
"""
import argparse
import os
import shutil
import subprocess
import sys

import numpy as np
import onnx
import pnnx
from onnx import helper, numpy_helper as nh

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "assets", "models")


def run(cmd, cwd):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, errors="replace")
    if r.returncode:
        sys.exit(f"{cmd}\n{r.stdout[-3000:]}\n{r.stderr[-3000:]}")
    return r.stdout + r.stderr


def set_shape(m, shape):
    dims = m.graph.input[0].type.tensor_type.shape.dim
    for d, v in zip(dims, shape):
        d.Clear()
        d.dim_value = v
    for o in m.graph.output:
        o.type.tensor_type.ClearField("shape")
    del m.graph.value_info[:]


def to_ncnn(path, shape, work):
    run([pnnx.EXEC_PATH, os.path.basename(path), f"inputshape=[{','.join(map(str, shape))}]", "fp16=0"], work)
    return path[:-5].replace("-", "_")


def strip_qdq(m):
    """Trả về model float và thang đo {tên tensor vào conv/gemm: (act, weights)}."""
    ini = {i.name: nh.to_array(i) for i in m.graph.initializer}
    rename, act, wscale, keep = {}, {}, {}, []
    for n in m.graph.node:
        if n.op_type == "QuantizeLinear":
            src = rename.get(n.input[0], n.input[0])
            s, z = float(ini[n.input[1]]), int(ini[n.input[2]])
            info = np.iinfo(ini[n.input[2]].dtype)
            act[src] = max(abs(info.min - z), abs(info.max - z)) * s
            rename[n.output[0]] = src
        elif n.op_type == "DequantizeLinear":
            if n.input[0] in ini:
                q, s = ini[n.input[0]], np.asarray(ini[n.input[1]], np.float32)
                shape = [-1] + [1] * (q.ndim - 1) if s.ndim else []
                w = q.astype(np.float32) * s.reshape(shape)
                m.graph.initializer.append(nh.from_array(w.astype(np.float32), n.output[0]))
                wscale[n.output[0]] = np.atleast_1d(s)
            else:
                rename[n.output[0]] = rename.get(n.input[0], n.input[0])
        else:
            for i, x in enumerate(n.input):
                n.input[i] = rename.get(x, x)
            keep.append(n)
    outs = {o.name for o in m.graph.output}
    assert not outs & set(rename), "đầu ra nằm sau DequantizeLinear"
    scales = [(n.op_type, act[n.input[0]], wscale[n.input[1]], ini_dim(m, n.input[1]))
              for n in keep if n.op_type in ("Conv", "Gemm")]
    del m.graph.node[:]
    m.graph.node.extend(keep)
    used = {x for n in keep for x in n.input}
    left = [i for i in m.graph.initializer if i.name in used]
    del m.graph.initializer[:]
    m.graph.initializer.extend(left)
    return scales


def ini_dim(m, name):
    return next(list(i.dims) for i in m.graph.initializer if i.name == name)


def write_table(param, scales, path):
    """Bảng scale cho ncnn2int8; thứ tự conv/fc trong .param trùng thứ tự node ONNX."""
    layers = [l.split() for l in open(param).read().splitlines()[2:]]
    layers = [l for l in layers if l[0] in ("Convolution", "InnerProduct")]
    assert len(layers) == len(scales), (len(layers), len(scales))
    wl, al = [], []
    for l, (op, a, w, dims) in zip(layers, scales):
        assert (l[0] == "Convolution") == (op == "Conv")
        n = dims[0]
        p = dict(x.split("=") for x in l if "=" in x)
        assert int(p["0"]) == n, (l[1], n)
        w = np.broadcast_to(w, (n,))
        wl.append(f"{l[1]}_param_0 " + " ".join(f"{1 / x:.8g}" for x in w))
        al.append(f"{l[1]} {127 / a:.8g}")
    open(path, "w").write("\n".join(wl + al) + "\n")


def main():
    ap = argparse.ArgumentParser()
    for a in ("ir50", "yunet", "ncnn2int8", "work"):
        ap.add_argument("--" + a, required=True)
    a = ap.parse_args()
    os.makedirs(a.work, exist_ok=True)
    os.makedirs(OUT, exist_ok=True)

    m = onnx.load(a.yunet)
    shape = [1, 3, 320, 320]
    set_shape(m, shape)
    p = os.path.join(a.work, "yunet.onnx")
    onnx.save(m, p)
    b = to_ncnn(p, shape, a.work)
    for e in ("param", "bin"):
        shutil.copy(f"{b}.ncnn.{e}", os.path.join(OUT, f"yunet.{e}"))

    m = onnx.load(a.ir50)
    scales = strip_qdq(m)
    shape = [1, 3, 112, 112]
    set_shape(m, shape)
    p = os.path.join(a.work, "ir50.onnx")
    onnx.save(m, p)
    b = to_ncnn(p, shape, a.work)
    table = os.path.join(a.work, "ir50.table")
    write_table(f"{b}.ncnn.param", scales, table)
    out = [os.path.join(OUT, f"sface_ir50_int8.{e}") for e in ("param", "bin")]
    run([os.path.abspath(a.ncnn2int8), f"{b}.ncnn.param", f"{b}.ncnn.bin", *map(os.path.abspath, out), table], None)


if __name__ == "__main__":
    main()
