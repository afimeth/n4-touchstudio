"""MediaPipe hand_landmarks_detector.tflite (Apache-2.0) -> Core ML, checked against the original.

hand_landmarks_detector.tflite is inside hand_landmarker.task from Google. Needs torch 2.7, coremltools, tflite, ai-edge-litert.
  python3 convert-hand-model.py hand_landmarks_detector.tflite HandLandmarks.mlpackage
  xcrun coremlcompiler compile HandLandmarks.mlpackage Resources
"""
import sys, numpy as np, tflite, torch, torch.nn.functional as F
src, out = sys.argv[1], sys.argv[2]
raw = open(src, 'rb').read(); m = tflite.Model.GetRootAsModel(raw, 0); g = m.Subgraphs(0)
N = {v: k for k, v in vars(tflite.BuiltinOperator).items() if isinstance(v, int)}
DT = {0: np.float32, 1: np.float16, 2: np.int32}
def shape(i): return [int(x) for x in g.Tensors(i).ShapeAsNumpy()] if g.Tensors(i).ShapeLength() else []
def const(i):
    b = m.Buffers(g.Tensors(i).Buffer())
    return np.frombuffer(b.DataAsNumpy().tobytes(), DT[g.Tensors(i).Type()]).reshape(shape(i)) if b.DataLength() else None
def opt(o, c): x = c(); x.Init(o.BuiltinOptions().Bytes, o.BuiltinOptions().Pos); return x
def act(x, a): return {0: lambda: x, 1: lambda: F.relu(x), 3: lambda: torch.clamp(x, 0, 6)}[a]()
class Net(torch.nn.Module):
    def __init__(s):
        super().__init__(); s.ops = []; C = {}
        for n in range(g.OperatorsLength()):
            o = g.Operators(n); k = m.OperatorCodes(o.OpcodeIndex()); name = N[max(k.BuiltinCode(), k.DeprecatedBuiltinCode())]
            I = [int(i) for i in o.InputsAsNumpy()]; O = int(o.OutputsAsNumpy()[0])
            if name == 'DEQUANTIZE': C[O] = const(I[0]).astype(np.float32); continue
            def w(i, perm=None):
                a = C.get(i); a = const(i) if a is None else a
                if a is None: return None
                a = torch.tensor(np.array(a)); a = a.permute(perm) if perm else a
                key = f'c{len(list(s.buffers()))}'; s.register_buffer(key, a.contiguous()); return key
            e = dict(op=name, i=I, o=O)
            if 'CONV' in name:
                dw = name[0] == 'D'; p = opt(o, tflite.DepthwiseConv2DOptions if dw else tflite.Conv2DOptions)
                e.update(w=w(I[1], (3, 0, 1, 2) if dw else (0, 3, 1, 2)), b=w(I[2]), a=p.FusedActivationFunction(), s=(p.StrideH(), p.StrideW()), g=shape(I[0])[3] if dw else 1)
                assert p.DilationHFactor() == 1
                pad = []
                for d in (2, 1):     # torch wants x first; TensorFlow's SAME puts the odd pixel last
                    K, S, n_ = shape(I[1])[d], e['s'][d - 1], shape(I[0])[d]
                    t = max((-(-n_ // S) - 1) * S + K - n_, 0) if p.Padding() == 0 else 0; pad += [t // 2, t - t // 2]
                e['pad'] = pad
            elif name == 'FULLY_CONNECTED': e.update(w=w(I[1]), b=w(I[2]), a=opt(o, tflite.FullyConnectedOptions).FusedActivationFunction())
            elif name == 'ADD': e['a'] = opt(o, tflite.AddOptions).FusedActivationFunction(); assert all(i not in C and const(i) is None for i in I)
            elif name == 'MEAN': assert sorted(const(I[1]).tolist()) == [1, 2]
            s.ops.append(e)
        s.out = [int(i) for i in g.OutputsAsNumpy()]; s.inp = int(g.InputsAsNumpy()[0])
    def forward(s, image):
        v = {s.inp: image}; B = lambda k: getattr(s, k) if k else None
        for e in s.ops:
            x = v[e['i'][0]]; n = e['op']
            if 'CONV' in n:
                p = e['pad']; same = p[0] == p[1] and p[2] == p[3]
                x = act(F.conv2d(x if same else F.pad(x, p), B(e['w']), B(e['b']), e['s'], (p[2], p[0]) if same else 0, 1, e['g']), e['a'])
            elif n == 'ADD': x = act(x + v[e['i'][1]], e['a'])
            elif n == 'MEAN': x = x.mean((2, 3))
            elif n == 'FULLY_CONNECTED': x = act(F.linear(x, B(e['w']), B(e['b'])), e['a'])
            elif n == 'LOGISTIC': x = torch.sigmoid(x)
            else: raise SystemExit(n)
            v[e['o']] = x
        return tuple(v[i] for i in s.out)
net = Net().eval()
from ai_edge_litert.interpreter import Interpreter
it = Interpreter(src); it.allocate_tensors(); worst = 0
for k in range(4):
    x = np.random.rand(1, 224, 224, 3).astype(np.float32)
    it.set_tensor(it.get_input_details()[0]['index'], x); it.invoke()
    a = [it.get_tensor(i) for i in g.OutputsAsNumpy()]
    with torch.no_grad(): b = net(torch.tensor(x.transpose(0, 3, 1, 2).copy()))
    d = [float(np.abs(p - q.numpy()).max()) for p, q in zip(a, b)]; print('difference landmarks px, presence, handed, world m:', d, 'presence', a[1].ravel(), 'handed', a[2].ravel()); worst = max(worst, d[0])
assert worst < .05
import coremltools as ct
t = torch.jit.trace(net, torch.rand(1, 3, 224, 224))
c = ct.convert(t, inputs=[ct.ImageType('image', (1, 3, 224, 224), scale=1 / 255, color_layout=ct.colorlayout.RGB)], outputs=[ct.TensorType(n) for n in ('points', 'presence', 'handed', 'world')],
               minimum_deployment_target=ct.target.macOS14, compute_precision=ct.precision.FLOAT16)
c.author = 'Google MediaPipe hand landmarks (Apache-2.0), converted'; c.save(out)
