import AniCore
import Foundation
#if canImport(Accelerate)
import Accelerate
#endif
#if canImport(CoreGraphics) && canImport(ImageIO)
import CoreGraphics
import ImageIO
#endif

// MARK: - Web Captcha Detection & Classification

public enum WebCaptchaKind: String, Equatable, Sendable {
    case image
    case cloudflare
    case cloudflareTurnstile
    case slider
    case unknown
}

/// Heuristic HTML captcha classifier matching Animeko's `WebCaptchaDetector`.
public enum WebCaptchaDetector {
    public static func detect(pageURL: String, html: String) -> WebCaptchaKind? {
        let lowerHTML = html.lowercased()
        let lowerURL = pageURL.lowercased()

        if lowerHTML.contains("cf-turnstile")
            || lowerHTML.contains("turnstile.render")
            || lowerHTML.contains("challenges.cloudflare.com/turnstile") {
            return .cloudflareTurnstile
        }

        if lowerHTML.contains("puzzle-container") {
            return .slider
        }

        let hasCFURL = lowerURL.contains("__cf_chl_")
            || lowerURL.contains("/cdn-cgi/challenge-platform/h/")
            || lowerURL.contains("/cdn-cgi/challenge-platform/orchestrate/")
        let hasCFTitle = lowerHTML.contains("<title>just a moment")
            || lowerHTML.contains("checking your browser before accessing")
        let hasCFText = lowerHTML.contains("challenge-error-text")
            || lowerHTML.contains("enable javascript and cookies to continue")
            || lowerHTML.contains("cf-browser-verification")
            || lowerHTML.contains("id=\"cf-challenge\"")
            || lowerHTML.contains("id='cf-challenge'")
        let hasCFScript = lowerHTML.contains("window._cf_chl_opt")
            || lowerHTML.contains("__cf_chl_")
            || lowerHTML.contains("/cdn-cgi/challenge-platform/")

        if hasCFURL || hasCFText || hasCFScript || (hasCFTitle && (lowerHTML.contains("cf-ray") || lowerHTML.contains("challenge-platform"))) {
            return .cloudflare
        }

        let hasInlineVerifyInput = lowerHTML.contains("name=\"verify\"")
            || lowerHTML.contains("name='verify'")
            || html.contains("placeholder=\"请输入验证码\"")
            || html.contains("placeholder='请输入验证码'")
            || html.contains("placeholder=\"請輸入驗證碼\"")
            || html.contains("placeholder='請輸入驗證碼'")
        let hasInlineVerifyImage = lowerHTML.contains("ds-verify-img")
            || lowerHTML.contains("/verify/index.html")
            || lowerHTML.contains("index.php/verify")
        let hasInlineVerifySubmit = lowerHTML.contains("verify-submit")
            || lowerHTML.contains("/ajax/verify_check")
            || html.contains("提交验证")
            || html.contains("提交驗證")

        if (hasInlineVerifyInput && (hasInlineVerifyImage || hasInlineVerifySubmit))
            || (hasInlineVerifyImage && hasInlineVerifySubmit) {
            return .image
        }

        if lowerHTML.contains("需要输入验证码") || lowerHTML.contains("id=\"slg-box\"") {
            return .unknown
        }

        return nil
    }
}

// MARK: - Native Swift + Accelerate ONNX Graph Engine (`captcha-v1.0.onnx`)

public enum OnnxEngineError: Error, LocalizedError, Sendable {
    case modelNotFound
    case invalidProtobuf(String)
    case unsupportedOperator(String)
    case executionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotFound: "找不到内置验证码模型 captcha-v1.0.onnx"
        case .invalidProtobuf(let msg): "ONNX 模型解析失败：\(msg)"
        case .unsupportedOperator(let op): "不支持的 ONNX 算子：\(op)"
        case .executionFailed(let msg): "ONNX 推理失败：\(msg)"
        }
    }
}

private struct OnnxTensor: Sendable {
    var shape: [Int]
    var floats: [Float]
    var ints: [Int64]
    var isInt64: Bool

    var count: Int {
        shape.isEmpty ? (isInt64 ? ints.count : floats.count) : shape.reduce(1, *)
    }

    static func floatTensor(shape: [Int], data: [Float]) -> OnnxTensor {
        OnnxTensor(shape: shape, floats: data, ints: [], isInt64: false)
    }

    static func int64Tensor(shape: [Int], data: [Int64]) -> OnnxTensor {
        OnnxTensor(shape: shape, floats: [], ints: data, isInt64: true)
    }
}

private enum OnnxAttrValue: Sendable {
    case float(Float)
    case int(Int64)
    case ints([Int64])
    case tensor(OnnxTensor)
}

private struct OnnxNode: Sendable {
    let opType: String
    let inputs: [String]
    let outputs: [String]
    let attributes: [String: OnnxAttrValue]
}

/// Zero-dependency ONNX Protobuf loader and forward-pass engine supporting the full operator set
/// used by Animeko's `captcha-v1.0.onnx` ensemble CNN model.
private final class OnnxGraphEngine: Sendable {
    private let initializers: [String: OnnxTensor]
    private let nodes: [OnnxNode]

    init(modelData: Data) throws {
        let modelFields = try Self.parseFields(modelData)
        guard let graphData = modelFields.first(where: { $0.fieldNumber == 7 })?.bytes else {
            throw OnnxEngineError.invalidProtobuf("Missing GraphProto (field 7)")
        }
        let graphFields = try Self.parseFields(graphData)

        var parsedInitializers: [String: OnnxTensor] = [:]
        var parsedNodes: [OnnxNode] = []

        for field in graphFields {
            if field.fieldNumber == 5, let tensorData = field.bytes {
                let (name, tensor) = try Self.parseTensorProto(tensorData)
                if !name.isEmpty {
                    parsedInitializers[name] = tensor
                }
            } else if field.fieldNumber == 1, let nodeData = field.bytes {
                parsedNodes.append(try Self.parseNodeProto(nodeData))
            }
        }
        self.initializers = parsedInitializers
        self.nodes = parsedNodes
    }

    func run(inputName: String, input: OnnxTensor, outputName: String) throws -> OnnxTensor {
        var env = initializers
        env[inputName] = input

        for node in nodes {
            switch node.opType {
            case "Constant":
                guard let attr = node.attributes["value"], case .tensor(let t) = attr, let out = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Constant missing tensor value")
                }
                env[out] = t

            case "Conv":
                guard node.inputs.count >= 2,
                      let x = env[node.inputs[0]],
                      let w = env[node.inputs[1]],
                      let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Conv missing inputs")
                }
                let bias = node.inputs.count >= 3 ? env[node.inputs[2]] : nil
                let strides = Self.intsAttr(node, "strides", default: [1, 1])
                let pads = Self.intsAttr(node, "pads", default: [0, 0, 0, 0])
                let dilations = Self.intsAttr(node, "dilations", default: [1, 1])
                let group = Int(Self.intAttr(node, "group", default: 1))
                env[outName] = try Self.execConv2D(x: x, w: w, b: bias, strides: strides, pads: pads, dilations: dilations, group: group)

            case "Sigmoid":
                guard let x = env[node.inputs[0]], let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Sigmoid missing input")
                }
                var out = [Float](repeating: 0, count: x.floats.count)
                for i in 0..<x.floats.count {
                    out[i] = 1.0 / (1.0 + expf(-x.floats[i]))
                }
                env[outName] = .floatTensor(shape: x.shape, data: out)

            case "Mul":
                guard node.inputs.count >= 2,
                      let a = env[node.inputs[0]],
                      let b = env[node.inputs[1]],
                      let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Mul missing inputs")
                }
                env[outName] = Self.execBinaryElementwise(a: a, b: b, op: *)

            case "Add":
                guard node.inputs.count >= 2,
                      let a = env[node.inputs[0]],
                      let b = env[node.inputs[1]],
                      let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Add missing inputs")
                }
                env[outName] = Self.execBinaryElementwise(a: a, b: b, op: +)

            case "AveragePool":
                guard let x = env[node.inputs[0]], let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("AveragePool missing input")
                }
                let kernel = Self.intsAttr(node, "kernel_shape", default: [2, 2])
                let strides = Self.intsAttr(node, "strides", default: kernel)
                let pads = Self.intsAttr(node, "pads", default: [0, 0, 0, 0])
                env[outName] = try Self.execAveragePool2D(x: x, kernel: kernel, strides: strides, pads: pads)

            case "Squeeze":
                guard let x = env[node.inputs[0]], let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Squeeze missing input")
                }
                let axes: [Int]
                if node.inputs.count >= 2, let axesTensor = env[node.inputs[1]] {
                    axes = axesTensor.ints.map { Int($0) }
                } else if case .ints(let rawAxes) = node.attributes["axes"] {
                    axes = rawAxes.map { Int($0) }
                } else {
                    axes = []
                }
                let rank = x.shape.count
                let normalizedAxes = Set(axes.map { $0 < 0 ? $0 + rank : $0 })
                let newShape = x.shape.enumerated().compactMap { idx, dim in
                    (normalizedAxes.isEmpty ? dim == 1 : normalizedAxes.contains(idx)) ? nil : dim
                }
                var squeezed = x
                squeezed.shape = newShape
                env[outName] = squeezed

            case "Unsqueeze":
                guard let x = env[node.inputs[0]], let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Unsqueeze missing input")
                }
                let axes: [Int]
                if node.inputs.count >= 2, let axesTensor = env[node.inputs[1]] {
                    axes = axesTensor.ints.map { Int($0) }
                } else if case .ints(let rawAxes) = node.attributes["axes"] {
                    axes = rawAxes.map { Int($0) }
                } else {
                    axes = [0]
                }
                let outRank = x.shape.count + axes.count
                let normalized = axes.map { $0 < 0 ? $0 + outRank : $0 }.sorted()
                var newShape = x.shape
                for ax in normalized {
                    newShape.insert(1, at: min(ax, newShape.count))
                }
                var unsqueezed = x
                unsqueezed.shape = newShape
                env[outName] = unsqueezed

            case "Transpose":
                guard let x = env[node.inputs[0]], let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Transpose missing input")
                }
                let perm = Self.intsAttr(node, "perm", default: Array((0..<x.shape.count).reversed()))
                env[outName] = Self.execTranspose(x: x, perm: perm)

            case "Gather":
                guard node.inputs.count >= 2,
                      let data = env[node.inputs[0]],
                      let indices = env[node.inputs[1]],
                      let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Gather missing inputs")
                }
                let axis = Int(Self.intAttr(node, "axis", default: 0))
                env[outName] = Self.execGather(data: data, indices: indices, axis: axis)

            case "Gemm":
                guard node.inputs.count >= 2,
                      let a = env[node.inputs[0]],
                      let b = env[node.inputs[1]],
                      let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Gemm missing inputs")
                }
                let c = node.inputs.count >= 3 ? env[node.inputs[2]] : nil
                let alpha = Self.floatAttr(node, "alpha", default: 1.0)
                let beta = Self.floatAttr(node, "beta", default: 1.0)
                let transB = Self.intAttr(node, "transB", default: 0) != 0
                env[outName] = try Self.execGemm(a: a, b: b, c: c, alpha: alpha, beta: beta, transB: transB)

            case "Concat":
                guard let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Concat missing output")
                }
                let tensors = try node.inputs.map { name -> OnnxTensor in
                    guard let t = env[name] else {
                        throw OnnxEngineError.executionFailed("Concat missing input \(name)")
                    }
                    return t
                }
                let axis = Int(Self.intAttr(node, "axis", default: 0))
                env[outName] = Self.execConcat(tensors: tensors, axis: axis)

            case "ReduceMean":
                guard let x = env[node.inputs[0]], let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("ReduceMean missing input")
                }
                let axes: [Int]
                if node.inputs.count >= 2, let axesTensor = env[node.inputs[1]] {
                    axes = axesTensor.ints.map { Int($0) }
                } else {
                    axes = Self.intsAttr(node, "axes", default: [])
                }
                let keepdims = Self.intAttr(node, "keepdims", default: 1) != 0
                env[outName] = Self.execReduceMean(x: x, axes: axes, keepdims: keepdims)

            case "Reshape":
                guard node.inputs.count >= 2,
                      let x = env[node.inputs[0]],
                      let shapeTensor = env[node.inputs[1]],
                      let outName = node.outputs.first else {
                    throw OnnxEngineError.executionFailed("Reshape missing inputs")
                }
                let total = x.count
                var target = shapeTensor.ints.map { Int($0) }
                var negIdx: Int?
                var knownProd = 1
                for i in 0..<target.count {
                    if target[i] == -1 {
                        negIdx = i
                    } else if target[i] == 0 {
                        target[i] = i < x.shape.count ? x.shape[i] : 1
                        knownProd *= target[i]
                    } else {
                        knownProd *= target[i]
                    }
                }
                if let negIdx {
                    target[negIdx] = total / max(knownProd, 1)
                }
                var reshaped = x
                reshaped.shape = target
                env[outName] = reshaped

            default:
                throw OnnxEngineError.unsupportedOperator(node.opType)
            }
        }

        guard let output = env[outputName] else {
            throw OnnxEngineError.executionFailed("Missing output tensor \(outputName)")
        }
        return output
    }

    // MARK: - Tensor Operators

    private static func execConv2D(
        x: OnnxTensor,
        w: OnnxTensor,
        b: OnnxTensor?,
        strides: [Int],
        pads: [Int],
        dilations: [Int],
        group: Int
    ) throws -> OnnxTensor {
        guard x.shape.count == 4, w.shape.count == 4 else {
            throw OnnxEngineError.executionFailed("Conv2D expects 4D NCHW tensors")
        }
        let n = x.shape[0], cIn = x.shape[1], hIn = x.shape[2], wIn = x.shape[3]
        let cOut = w.shape[0], cInPerGroup = w.shape[1], kH = w.shape[2], kW = w.shape[3]
        let strideH = strides[0], strideW = strides.count > 1 ? strides[1] : strides[0]
        let padTop = pads[0], padLeft = pads.count > 1 ? pads[1] : 0
        let padBottom = pads.count > 2 ? pads[2] : padTop
        let padRight = pads.count > 3 ? pads[3] : padLeft
        let dilH = dilations[0], dilW = dilations.count > 1 ? dilations[1] : dilations[0]

        let hOut = (hIn + padTop + padBottom - dilH * (kH - 1) - 1) / strideH + 1
        let wOut = (wIn + padLeft + padRight - dilW * (kW - 1) - 1) / strideW + 1
        let cOutPerGroup = cOut / group
        var output = [Float](repeating: 0, count: n * cOut * hOut * wOut)

        // Fast path for depthwise convolution (group == cIn == cOut)
        if group == cIn && group == cOut && cInPerGroup == 1 {
            for batch in 0..<n {
                for ch in 0..<cOut {
                    let bVal = b?.floats[ch] ?? 0
                    let inBase = (batch * cIn + ch) * hIn * wIn
                    let outBase = (batch * cOut + ch) * hOut * wOut
                    let wBase = ch * kH * kW
                    for oh in 0..<hOut {
                        let ihBase = oh * strideH - padTop
                        for ow in 0..<wOut {
                            let iwBase = ow * strideW - padLeft
                            var acc = bVal
                            for kh in 0..<kH {
                                let ih = ihBase + kh * dilH
                                guard ih >= 0 && ih < hIn else { continue }
                                let rowBase = inBase + ih * wIn
                                let wkBase = wBase + kh * kW
                                for kw in 0..<kW {
                                    let iw = iwBase + kw * dilW
                                    guard iw >= 0 && iw < wIn else { continue }
                                    acc += x.floats[rowBase + iw] * w.floats[wkBase + kw]
                                }
                            }
                            output[outBase + oh * wOut + ow] = acc
                        }
                    }
                }
            }
            return .floatTensor(shape: [n, cOut, hOut, wOut], data: output)
        }

        // General / pointwise convolution via im2col + BLAS SGEMM
        let spatialOut = hOut * wOut
        let colRows = cInPerGroup * kH * kW
        var col = [Float](repeating: 0, count: colRows * spatialOut)

        for batch in 0..<n {
            for g in 0..<group {
                let inChStart = g * cInPerGroup
                let outChStart = g * cOutPerGroup

                // im2col
                var colIdx = 0
                for ic in 0..<cInPerGroup {
                    let inChBase = (batch * cIn + inChStart + ic) * hIn * wIn
                    for kh in 0..<kH {
                        for kw in 0..<kW {
                            for oh in 0..<hOut {
                                let ih = oh * strideH - padTop + kh * dilH
                                if ih < 0 || ih >= hIn {
                                    for _ in 0..<wOut {
                                        col[colIdx] = 0
                                        colIdx += 1
                                    }
                                    continue
                                }
                                let rowBase = inChBase + ih * wIn
                                for ow in 0..<wOut {
                                    let iw = ow * strideW - padLeft + kw * dilW
                                    col[colIdx] = (iw >= 0 && iw < wIn) ? x.floats[rowBase + iw] : 0
                                    colIdx += 1
                                }
                            }
                        }
                    }
                }

                // GEMM: W_g [cOutPerGroup x colRows] * col [colRows x spatialOut] -> out_g [cOutPerGroup x spatialOut]
                let wOffset = outChStart * colRows
                let outOffset = (batch * cOut + outChStart) * spatialOut
                #if canImport(Accelerate)
                w.floats.withUnsafeBufferPointer { wPtr in
                    col.withUnsafeBufferPointer { colPtr in
                        output.withUnsafeMutableBufferPointer { outPtr in
                            vDSP_mmul(
                                wPtr.baseAddress! + wOffset,
                                1,
                                colPtr.baseAddress!,
                                1,
                                outPtr.baseAddress! + outOffset,
                                1,
                                vDSP_Length(cOutPerGroup),
                                vDSP_Length(spatialOut),
                                vDSP_Length(colRows)
                            )
                        }
                    }
                }
                #else
                for oc in 0..<cOutPerGroup {
                    let wRow = wOffset + oc * colRows
                    let oRow = outOffset + oc * spatialOut
                    for k in 0..<colRows {
                        let wVal = w.floats[wRow + k]
                        let colRow = k * spatialOut
                        for s in 0..<spatialOut {
                            output[oRow + s] += wVal * col[colRow + s]
                        }
                    }
                }
                #endif

                if let b {
                    for oc in 0..<cOutPerGroup {
                        let bVal = b.floats[outChStart + oc]
                        let oRow = outOffset + oc * spatialOut
                        for s in 0..<spatialOut {
                            output[oRow + s] += bVal
                        }
                    }
                }
            }
        }
        return .floatTensor(shape: [n, cOut, hOut, wOut], data: output)
    }

    private static func execBinaryElementwise(a: OnnxTensor, b: OnnxTensor, op: (Float, Float) -> Float) -> OnnxTensor {
        if a.shape == b.shape {
            var out = [Float](repeating: 0, count: a.floats.count)
            for i in 0..<a.floats.count {
                out[i] = op(a.floats[i], b.floats[i])
            }
            return .floatTensor(shape: a.shape, data: out)
        }
        let rank = max(a.shape.count, b.shape.count)
        let padA = Array(repeating: 1, count: rank - a.shape.count) + a.shape
        let padB = Array(repeating: 1, count: rank - b.shape.count) + b.shape
        let outShape = (0..<rank).map { max(padA[$0], padB[$0]) }
        let total = outShape.reduce(1, *)
        let strideA = computeStrides(padA)
        let strideB = computeStrides(padB)
        let strideOut = computeStrides(outShape)
        var out = [Float](repeating: 0, count: total)
        for idx in 0..<total {
            var rem = idx
            var idxA = 0
            var idxB = 0
            for d in 0..<rank {
                let coord = rem / strideOut[d]
                rem %= strideOut[d]
                idxA += (padA[d] == 1 ? 0 : coord) * strideA[d]
                idxB += (padB[d] == 1 ? 0 : coord) * strideB[d]
            }
            out[idx] = op(a.floats[idxA], b.floats[idxB])
        }
        return .floatTensor(shape: outShape, data: out)
    }

    private static func execAveragePool2D(x: OnnxTensor, kernel: [Int], strides: [Int], pads: [Int]) throws -> OnnxTensor {
        guard x.shape.count == 4 else { throw OnnxEngineError.executionFailed("AveragePool expects 4D tensor") }
        let n = x.shape[0], c = x.shape[1], hIn = x.shape[2], wIn = x.shape[3]
        let kH = kernel[0], kW = kernel.count > 1 ? kernel[1] : kernel[0]
        let sH = strides[0], sW = strides.count > 1 ? strides[1] : strides[0]
        let pT = pads[0], pL = pads.count > 1 ? pads[1] : 0
        let pB = pads.count > 2 ? pads[2] : pT
        let pR = pads.count > 3 ? pads[3] : pL
        let hOut = (hIn + pT + pB - kH) / sH + 1
        let wOut = (wIn + pL + pR - kW) / sW + 1
        var out = [Float](repeating: 0, count: n * c * hOut * wOut)

        for batch in 0..<n {
            for ch in 0..<c {
                let inBase = (batch * c + ch) * hIn * wIn
                let outBase = (batch * c + ch) * hOut * wOut
                for oh in 0..<hOut {
                    for ow in 0..<wOut {
                        var sum: Float = 0
                        var count = 0
                        for kh in 0..<kH {
                            let ih = oh * sH - pT + kh
                            guard ih >= 0 && ih < hIn else { continue }
                            for kw in 0..<kW {
                                let iw = ow * sW - pL + kw
                                guard iw >= 0 && iw < wIn else { continue }
                                sum += x.floats[inBase + ih * wIn + iw]
                                count += 1
                            }
                        }
                        out[outBase + oh * wOut + ow] = count > 0 ? sum / Float(count) : 0
                    }
                }
            }
        }
        return .floatTensor(shape: [n, c, hOut, wOut], data: out)
    }

    private static func execTranspose(x: OnnxTensor, perm: [Int]) -> OnnxTensor {
        let rank = x.shape.count
        let outShape = perm.map { x.shape[$0] }
        let inStrides = computeStrides(x.shape)
        let outStrides = computeStrides(outShape)
        let total = x.floats.count
        var out = [Float](repeating: 0, count: total)
        var coords = [Int](repeating: 0, count: rank)
        for outIdx in 0..<total {
            var rem = outIdx
            for d in 0..<rank {
                coords[d] = rem / outStrides[d]
                rem %= outStrides[d]
            }
            var inIdx = 0
            for d in 0..<rank {
                inIdx += coords[d] * inStrides[perm[d]]
            }
            out[outIdx] = x.floats[inIdx]
        }
        return .floatTensor(shape: outShape, data: out)
    }

    private static func execGather(data: OnnxTensor, indices: OnnxTensor, axis rawAxis: Int) -> OnnxTensor {
        let rank = data.shape.count
        let axis = rawAxis < 0 ? rawAxis + rank : rawAxis
        let outerSize = data.shape[0..<axis].reduce(1, *)
        let axisSize = data.shape[axis]
        let innerSize = data.shape[(axis + 1)...].reduce(1, *)
        let idxValues = indices.ints.map { idx -> Int in
            let v = Int(idx)
            return v < 0 ? v + axisSize : v
        }
        let outShape = Array(data.shape[0..<axis]) + indices.shape + Array(data.shape[(axis + 1)...])
        var out: [Float] = []
        out.reserveCapacity(outerSize * idxValues.count * innerSize)
        for o in 0..<outerSize {
            for iv in idxValues {
                let start = (o * axisSize + iv) * innerSize
                out.append(contentsOf: data.floats[start..<(start + innerSize)])
            }
        }
        return .floatTensor(shape: outShape, data: out)
    }

    private static func execGemm(a: OnnxTensor, b: OnnxTensor, c: OnnxTensor?, alpha: Float, beta: Float, transB: Bool) throws -> OnnxTensor {
        let m = a.shape.count == 1 ? 1 : a.shape[0]
        let k = a.shape.count == 1 ? a.shape[0] : a.shape[1]
        let n = transB ? b.shape[0] : b.shape[1]
        var out = [Float](repeating: 0, count: m * n)

        for row in 0..<m {
            for col in 0..<n {
                var sum: Float = 0
                if transB {
                    let bRow = col * k
                    let aRow = row * k
                    for i in 0..<k {
                        sum += a.floats[aRow + i] * b.floats[bRow + i]
                    }
                } else {
                    let aRow = row * k
                    for i in 0..<k {
                        sum += a.floats[aRow + i] * b.floats[i * n + col]
                    }
                }
                let biasVal: Float
                if let c {
                    biasVal = c.floats.count == n ? c.floats[col] : c.floats[row * n + col]
                } else {
                    biasVal = 0
                }
                out[row * n + col] = alpha * sum + beta * biasVal
            }
        }
        return .floatTensor(shape: [m, n], data: out)
    }

    private static func execConcat(tensors: [OnnxTensor], axis rawAxis: Int) -> OnnxTensor {
        let first = tensors[0]
        let rank = first.shape.count
        let axis = rawAxis < 0 ? rawAxis + rank : rawAxis
        var outShape = first.shape
        outShape[axis] = tensors.reduce(0) { $0 + $1.shape[axis] }

        let outerSize = first.shape[0..<axis].reduce(1, *)
        let innerSize = first.shape[(axis + 1)...].reduce(1, *)
        var out: [Float] = []
        out.reserveCapacity(outShape.reduce(1, *))

        for o in 0..<outerSize {
            for t in tensors {
                let chunkLen = t.shape[axis] * innerSize
                let start = o * chunkLen
                out.append(contentsOf: t.floats[start..<(start + chunkLen)])
            }
        }
        return .floatTensor(shape: outShape, data: out)
    }

    private static func execReduceMean(x: OnnxTensor, axes rawAxes: [Int], keepdims: Bool) -> OnnxTensor {
        let rank = x.shape.count
        let axes = Set((rawAxes.isEmpty ? Array(0..<rank) : rawAxes).map { $0 < 0 ? $0 + rank : $0 })
        var reducedShape: [Int] = []
        var divisor = 1
        for d in 0..<rank {
            if axes.contains(d) {
                divisor *= x.shape[d]
                reducedShape.append(1)
            } else {
                reducedShape.append(x.shape[d])
            }
        }
        let inStrides = computeStrides(x.shape)
        let redStrides = computeStrides(reducedShape)
        let outTotal = reducedShape.reduce(1, *)
        var accum = [Float](repeating: 0, count: outTotal)

        for idx in 0..<x.floats.count {
            var rem = idx
            var outIdx = 0
            for d in 0..<rank {
                let coord = rem / inStrides[d]
                rem %= inStrides[d]
                if !axes.contains(d) {
                    outIdx += coord * redStrides[d]
                }
            }
            accum[outIdx] += x.floats[idx]
        }
        let scale = 1.0 / Float(max(divisor, 1))
        for i in 0..<accum.count { accum[i] *= scale }

        let finalShape = keepdims
            ? reducedShape
            : x.shape.enumerated().compactMap { axes.contains($0.offset) ? nil : $0.element }
        return .floatTensor(shape: finalShape, data: accum)
    }

    private static func computeStrides(_ shape: [Int]) -> [Int] {
        guard !shape.isEmpty else { return [] }
        var strides = [Int](repeating: 1, count: shape.count)
        for i in stride(from: shape.count - 2, through: 0, by: -1) {
            strides[i] = strides[i + 1] * shape[i + 1]
        }
        return strides
    }

    // MARK: - Minimal Protobuf Wire Decoder for ONNX

    private struct ProtoField {
        let fieldNumber: Int
        let wireType: Int
        let varint: UInt64
        let bytes: Data?
    }

    private static func parseFields(_ data: Data) throws -> [ProtoField] {
        var fields: [ProtoField] = []
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            let tag = try readVarint(bytes, &offset)
            let fieldNum = Int(tag >> 3)
            let wireType = Int(tag & 7)
            switch wireType {
            case 0:
                let v = try readVarint(bytes, &offset)
                fields.append(ProtoField(fieldNumber: fieldNum, wireType: 0, varint: v, bytes: nil))
            case 1:
                guard offset + 8 <= bytes.count else { throw OnnxEngineError.invalidProtobuf("Truncated fixed64") }
                let slice = Data(bytes[offset..<(offset + 8)])
                offset += 8
                fields.append(ProtoField(fieldNumber: fieldNum, wireType: 1, varint: 0, bytes: slice))
            case 2:
                let len = Int(try readVarint(bytes, &offset))
                guard offset + len <= bytes.count else { throw OnnxEngineError.invalidProtobuf("Truncated length-delimited") }
                let slice = Data(bytes[offset..<(offset + len)])
                offset += len
                fields.append(ProtoField(fieldNumber: fieldNum, wireType: 2, varint: 0, bytes: slice))
            case 5:
                guard offset + 4 <= bytes.count else { throw OnnxEngineError.invalidProtobuf("Truncated fixed32") }
                let slice = Data(bytes[offset..<(offset + 4)])
                offset += 4
                fields.append(ProtoField(fieldNumber: fieldNum, wireType: 5, varint: 0, bytes: slice))
            default:
                throw OnnxEngineError.invalidProtobuf("Unknown wire type \(wireType)")
            }
        }
        return fields
    }

    private static func readVarint(_ bytes: [UInt8], _ offset: inout Int) throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count {
            let b = bytes[offset]
            offset += 1
            result |= UInt64(b & 0x7F) << shift
            if (b & 0x80) == 0 { return result }
            shift += 7
            if shift > 63 { throw OnnxEngineError.invalidProtobuf("Varint overflow") }
        }
        throw OnnxEngineError.invalidProtobuf("Unexpected EOF in varint")
    }

    private static func parsePackedInt64(_ data: Data) throws -> [Int64] {
        let bytes = [UInt8](data)
        var offset = 0
        var out: [Int64] = []
        while offset < bytes.count {
            out.append(Int64(bitPattern: try readVarint(bytes, &offset)))
        }
        return out
    }

    private static func parseTensorProto(_ data: Data) throws -> (String, OnnxTensor) {
        let fields = try parseFields(data)
        var dims: [Int] = []
        var dataType = 1
        var name = ""
        var floats: [Float] = []
        var ints: [Int64] = []
        var rawData: Data?

        for f in fields {
            switch f.fieldNumber {
            case 1: // dims (repeated int64)
                if f.wireType == 2, let b = f.bytes {
                    dims.append(contentsOf: try parsePackedInt64(b).map { Int($0) })
                } else {
                    dims.append(Int(Int64(bitPattern: f.varint)))
                }
            case 2: // data_type
                dataType = Int(f.varint)
            case 4: // float_data
                if f.wireType == 2, let b = f.bytes {
                    floats.append(contentsOf: readLittleEndianFloats(b))
                } else if let b = f.bytes {
                    floats.append(contentsOf: readLittleEndianFloats(b))
                }
            case 7: // int64_data
                if f.wireType == 2, let b = f.bytes {
                    ints.append(contentsOf: try parsePackedInt64(b))
                } else {
                    ints.append(Int64(bitPattern: f.varint))
                }
            case 8: // name
                if let b = f.bytes { name = String(data: b, encoding: .utf8) ?? "" }
            case 9: // raw_data
                rawData = f.bytes
            default:
                break
            }
        }

        if dataType == 7 { // INT64
            if let rawData, ints.isEmpty {
                ints = readLittleEndianInt64s(rawData)
            }
            return (name, .int64Tensor(shape: dims, data: ints))
        } else { // FLOAT32
            if let rawData, floats.isEmpty {
                floats = readLittleEndianFloats(rawData)
            }
            return (name, .floatTensor(shape: dims, data: floats))
        }
    }

    private static func parseNodeProto(_ data: Data) throws -> OnnxNode {
        let fields = try parseFields(data)
        var inputs: [String] = []
        var outputs: [String] = []
        var opType = ""
        var attrs: [String: OnnxAttrValue] = [:]

        for f in fields {
            switch f.fieldNumber {
            case 1:
                if let b = f.bytes { inputs.append(String(data: b, encoding: .utf8) ?? "") }
            case 2:
                if let b = f.bytes { outputs.append(String(data: b, encoding: .utf8) ?? "") }
            case 4:
                if let b = f.bytes { opType = String(data: b, encoding: .utf8) ?? "" }
            case 5:
                if let b = f.bytes, let (k, v) = try parseAttributeProto(b) {
                    attrs[k] = v
                }
            default:
                break
            }
        }
        return OnnxNode(opType: opType, inputs: inputs, outputs: outputs, attributes: attrs)
    }

    private static func parseAttributeProto(_ data: Data) throws -> (String, OnnxAttrValue)? {
        let fields = try parseFields(data)
        var name = ""
        var attrType = 0
        var floatVal: Float = 0
        var intVal: Int64 = 0
        var intsVal: [Int64] = []
        var tensorVal: OnnxTensor?

        for f in fields {
            switch f.fieldNumber {
            case 1:
                if let b = f.bytes { name = String(data: b, encoding: .utf8) ?? "" }
            case 2:
                if let b = f.bytes, b.count == 4 {
                    floatVal = readLittleEndianFloats(b)[0]
                }
            case 3:
                intVal = Int64(bitPattern: f.varint)
            case 5:
                if let b = f.bytes {
                    tensorVal = try parseTensorProto(b).1
                }
            case 8: // ints (repeated int64)
                if f.wireType == 2, let b = f.bytes {
                    intsVal.append(contentsOf: try parsePackedInt64(b))
                } else {
                    intsVal.append(Int64(bitPattern: f.varint))
                }
            case 20:
                attrType = Int(f.varint)
            default:
                break
            }
        }
        guard !name.isEmpty else { return nil }
        switch attrType {
        case 1: return (name, .float(floatVal))
        case 2: return (name, .int(intVal))
        case 4:
            if let tensorVal { return (name, .tensor(tensorVal)) }
            return nil
        case 7: return (name, .ints(intsVal))
        default: return nil
        }
    }

    private static func readLittleEndianFloats(_ data: Data) -> [Float] {
        let count = data.count / 4
        var out = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                let bits = raw.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                out[i] = Float(bitPattern: UInt32(littleEndian: bits))
            }
        }
        return out
    }

    private static func readLittleEndianInt64s(_ data: Data) -> [Int64] {
        let count = data.count / 8
        var out = [Int64](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            for i in 0..<count {
                let val = raw.loadUnaligned(fromByteOffset: i * 8, as: Int64.self)
                out[i] = Int64(littleEndian: val)
            }
        }
        return out
    }

    private static func floatAttr(_ node: OnnxNode, _ key: String, default def: Float) -> Float {
        if case .float(let v) = node.attributes[key] { return v }
        return def
    }

    private static func intAttr(_ node: OnnxNode, _ key: String, default def: Int64) -> Int64 {
        if case .int(let v) = node.attributes[key] { return v }
        return def
    }

    private static func intsAttr(_ node: OnnxNode, _ key: String, default def: [Int]) -> [Int] {
        if case .ints(let arr) = node.attributes[key] { return arr.map { Int($0) } }
        return def
    }
}

// MARK: - On-Device Offline ONNX Image Captcha Recognizer

/// Offline 4-digit numeric captcha recognizer executing Animeko's bundled `captcha-v1.0.onnx` model on-device.
public actor OnnxImageCaptchaRecognizer {
    public static let shared = OnnxImageCaptchaRecognizer()

    private static let inputName = "input"
    private static let outputName = "logits"
    private static let inputWidth = 96
    private static let inputHeight = 32
    private static let captchaLength = 4
    private static let digitCount = 10

    private var cachedEngine: OnnxGraphEngine?

    public init() {}

    /// Recognizes a 4-digit numeric captcha directly from raw PNG/JPEG/GIF image bytes.
    public func recognize(imageData: Data) throws -> String? {
        guard !imageData.isEmpty else { return nil }
        guard let pixels = preprocessImage(imageData) else { return nil }
        return try recognize(preprocessedPixels: pixels)
    }

    /// Runs inference directly on preprocessed `[1, 1, 32, 96]` normalized grayscale floats (directly unit-testable).
    public func recognize(preprocessedPixels: [Float]) throws -> String? {
        guard preprocessedPixels.count == Self.inputWidth * Self.inputHeight else { return nil }
        let engine = try loadEngineIfNeeded()
        let input = OnnxTensor.floatTensor(
            shape: [1, 1, Self.inputHeight, Self.inputWidth],
            data: preprocessedPixels
        )
        let output = try engine.run(inputName: Self.inputName, input: input, outputName: Self.outputName)
        guard output.floats.count >= Self.captchaLength * Self.digitCount else { return nil }

        var answer = ""
        answer.reserveCapacity(Self.captchaLength)
        for pos in 0..<Self.captchaLength {
            let base = pos * Self.digitCount
            var bestDigit = 0
            var bestScore = output.floats[base]
            for d in 1..<Self.digitCount {
                let s = output.floats[base + d]
                if s > bestScore {
                    bestScore = s
                    bestDigit = d
                }
            }
            answer.append(String(bestDigit))
        }
        return answer
    }

    private func loadEngineIfNeeded() throws -> OnnxGraphEngine {
        if let cachedEngine { return cachedEngine }
        let url = Bundle.module.url(forResource: "captcha-v1.0", withExtension: "onnx")
            ?? Bundle.main.url(forResource: "captcha-v1.0", withExtension: "onnx")
            ?? Bundle.main.url(forResource: "captcha-v1.0", withExtension: "onnx", subdirectory: "Models")
        guard let url, let data = try? Data(contentsOf: url) else {
            throw OnnxEngineError.modelNotFound
        }
        let engine = try OnnxGraphEngine(modelData: data)
        cachedEngine = engine
        return engine
    }

    private func preprocessImage(_ data: Data) -> [Float]? {
        #if canImport(CoreGraphics) && canImport(ImageIO)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let w = Self.inputWidth
        let h = Self.inputHeight
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let drawn = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let ptr = buf.baseAddress,
                  let ctx = CGContext(
                    data: ptr,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: w * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else {
                return false
            }
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }

        var pixels = [Float](repeating: 0, count: w * h)
        for i in 0..<(w * h) {
            let offset = i * 4
            let r = Int(rgba[offset])
            let g = Int(rgba[offset + 1])
            let b = Int(rgba[offset + 2])
            let gray = (299 * r + 587 * g + 114 * b + 500) / 1000
            pixels[i] = Float(gray) / 255.0
        }
        return pixels
        #else
        return nil
        #endif
    }
}

// MARK: - Automatic MacCMS Image Captcha HTTP Solver

/// Solves MacCMS image captchas headlessly using `OnnxImageCaptchaRecognizer` and persists
/// verified session cookies in `HTTPCookieStorage.shared`.
public struct MacCMSImageCaptchaSolver: Sendable {
    private let recognizer: OnnxImageCaptchaRecognizer

    public init(recognizer: OnnxImageCaptchaRecognizer = .shared) {
        self.recognizer = recognizer
    }

    /// Attempts up to 4 offline ONNX captcha solve rounds for a MacCMS verification page.
    /// Returns the unlocked HTML body of `pageURL` when solved, or `nil` if unsuccessful.
    public func attemptSolve(
        pageURL: URL,
        headers: [String: String] = [:],
        maxAttempts: Int = 4
    ) async -> String? {
        guard let scheme = pageURL.scheme, let host = pageURL.host else { return nil }
        let origin = pageURL.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"

        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.httpCookieStorage = HTTPCookieStorage.shared
        sessionConfig.httpShouldSetCookies = true
        let session = URLSession(configuration: sessionConfig)

        var previousImage: Data?
        for attempt in 0..<maxAttempts {
            if Task.isCancelled { return nil }
            let stamp = Int64(Date().timeIntervalSince1970 * 1000)
            guard let captchaURL = URL(string: "\(origin)/index.php/verify/index.html?_ani_captcha=\(stamp)-\(attempt)") else {
                continue
            }
            var imgReq = URLRequest(url: captchaURL)
            for (k, v) in headers { imgReq.setValue(v, forHTTPHeaderField: k) }
            imgReq.setValue(pageURL.absoluteString, forHTTPHeaderField: "Referer")

            guard let (imgData, imgRes) = try? await session.data(for: imgReq),
                  let httpRes = imgRes as? HTTPURLResponse,
                  (200..<300).contains(httpRes.statusCode),
                  !imgData.isEmpty,
                  imgData != previousImage else {
                try? await Task.sleep(for: .milliseconds(300))
                continue
            }
            previousImage = imgData

            guard let answer = (try? await recognizer.recognize(imageData: imgData))?.trimmingCharacters(in: .whitespacesAndNewlines),
                  answer.count == 4, answer.allSatisfy(\.isNumber) else {
                continue
            }

            guard let verifyURL = URL(string: "\(origin)/index.php/ajax/verify_check?type=search&verify=\(answer)") else {
                continue
            }
            var verifyReq = URLRequest(url: verifyURL)
            verifyReq.httpMethod = "POST"
            for (k, v) in headers { verifyReq.setValue(v, forHTTPHeaderField: k) }
            verifyReq.setValue(pageURL.absoluteString, forHTTPHeaderField: "Referer")
            verifyReq.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")

            guard let (verifyData, verifyRes) = try? await session.data(for: verifyReq),
                  let verifyHTTP = verifyRes as? HTTPURLResponse,
                  (200..<300).contains(verifyHTTP.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: verifyData) as? [String: Any],
                  (json["code"] as? Int) == 1 else {
                try? await Task.sleep(for: .milliseconds(250))
                continue
            }

            // Re-fetch original page now that the verified session cookie is stored.
            var retryReq = URLRequest(url: pageURL)
            for (k, v) in headers { retryReq.setValue(v, forHTTPHeaderField: k) }
            if let (htmlData, retryRes) = try? await session.data(for: retryReq),
               let retryHTTP = retryRes as? HTTPURLResponse,
               (200..<300).contains(retryHTTP.statusCode),
               let html = String(data: htmlData, encoding: .utf8),
               WebCaptchaDetector.detect(pageURL: pageURL.absoluteString, html: html) == nil {
                return html
            }
        }
        return nil
    }
}
