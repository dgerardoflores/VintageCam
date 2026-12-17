import Foundation
import Metal

// Se procesan bloques de filas para limitar la memoria de las fotos grandes.
enum MetalGrade {
    // Metal compila esta función una sola vez en el dispositivo.
    private static let shaderSource = #"""
#include <metal_stdlib>
using namespace metal;

struct GradeParams {
    float4 tone;    // saturation, contrast, lift, exposure
    float4 color;   // warmth, tint, teal shadows, gold highlights
    float4 texture; // grain, vignette, original vintage flag, intensity
    uint4 dims;     // width, height, starting row, tile pixel count
};

static float randomFilm(uint x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return float(x & 65535u) / 65535.0f - 0.5f;
}

kernel void filmGrade(device const uchar4 *src [[buffer(0)]],
                      device uchar4 *dst [[buffer(1)]],
                      constant GradeParams &p [[buffer(2)]],
                      uint i [[thread_position_in_grid]]) {
    if (i >= p.dims.w) return;
    uint x = i % p.dims.x;
    uint y = i / p.dims.x + p.dims.z;
    uint index = y * p.dims.x + x;
    float3 c = float3(src[i].rgb) / 255.0f;
    float l = dot(c, float3(0.2126f, 0.7152f, 0.0722f));
    float dx = (float(x) / float(p.dims.x) - 0.5f) * 2.0f;
    float dy = (float(y) / float(p.dims.y) - 0.5f) * 2.0f;
    float fine = randomFilm(index + 173u);
    float cluster = randomFilm((y / 2u) * ((p.dims.x + 1u) / 2u) + x / 2u + 839u);
    float noise = (fine * 0.82f + cluster * 0.18f) * p.texture.x;
    float3 graded;
    if (p.texture.z > 0.5f) {
        float mid = 1.0f - abs(2.0f*l - 1.0f);
        float edge = max(0.0f, (dx*dx + dy*dy - 0.55f) / 1.45f);
        float v = 1.0f - 0.06f * edge * edge;
        graded = ((mix(float3(l), c, 0.84f)*0.91f
                   + float3(0.047f, 0.037f, 0.029f)
                   + float3(0.033f, 0.010f, -0.021f)*(0.55f + 0.45f*mid))*v) + noise;
    } else {
        float shadow = (1.0f-l)*(1.0f-l);
        float highlight = l*l;
        float edge = max(0.0f, (dx*dx + dy*dy - 0.40f) / 1.60f);
        float v = 1.0f - p.texture.y*edge*edge;
        float warm = p.color.x*(0.55f + 0.45f*l);
        float3 cast = float3(warm + p.color.y*0.5f - p.color.z*shadow + p.color.w*highlight,
                             p.color.z*shadow*0.35f - p.color.y*0.5f + p.color.w*highlight*0.4f,
                             -warm + p.color.y*0.5f + p.color.z*shadow*0.5f - p.color.w*highlight);
        graded = ((((mix(float3(l), c, p.tone.x)*p.tone.w - 0.5f)*p.tone.y
                    + 0.5f + p.tone.z + cast)*v) + noise);
    }
    float3 outColor = clamp(mix(c, graded, p.texture.w), 0.0f, 1.0f);
    dst[i] = uchar4(uchar3(outColor*255.0f + 0.5f), 255);
}
"""#

    private struct Params {
        var tone: SIMD4<Float>
        var color: SIMD4<Float>
        var texture: SIMD4<Float>
        var dims: SIMD4<UInt32>
    }
    private final class Engine {
        let device: MTLDevice
        let queue: MTLCommandQueue
        let pipeline: MTLComputePipelineState
        init?() {
            guard let device = MTLCreateSystemDefaultDevice(),
                  let queue = device.makeCommandQueue(),
                  let library = try? device.makeLibrary(source: MetalGrade.shaderSource, options: nil),
                  let function = library.makeFunction(name: "filmGrade"),
                  let pipeline = try? device.makeComputePipelineState(function: function) else { return nil }
            self.device = device
            self.queue = queue
            self.pipeline = pipeline
        }
    }
    private static let engine = Engine()

    static func apply(_ pixels: UnsafeMutablePointer<UInt8>, width: Int, height: Int,
                      style: PhotoStyle, intensity: Float, grain: Float) -> Bool {
        guard let e = engine else { return false }
        if intensity == 0 { return true }
        let r = style.recipe
        let original = style == .originalVintage
        var start = 0
        while start < height {
            let rows = min(512, height - start)
            let count = width * rows
            let length = count * 4
            let ptr = pixels.advanced(by: start * width * 4)
            guard let input = e.device.makeBuffer(bytes: ptr, length: length, options: .storageModeShared),
                  let output = e.device.makeBuffer(length: length, options: .storageModeShared),
                  let command = e.queue.makeCommandBuffer(),
                  let encoder = command.makeComputeCommandEncoder() else { return false }
            var params = Params(tone: SIMD4(r.saturation, r.contrast, r.lift, r.exposure),
                                color: SIMD4(r.warmth, r.tint, r.shadowTeal, r.highlightGold),
                                texture: SIMD4((original ? 0.040 : r.grain) * grain, r.vignette,
                                               original ? 1 : 0, intensity),
                                dims: SIMD4(UInt32(width), UInt32(height), UInt32(start), UInt32(count)))
            encoder.setComputePipelineState(e.pipeline)
            encoder.setBuffer(input, offset: 0, index: 0)
            encoder.setBuffer(output, offset: 0, index: 1)
            encoder.setBytes(&params, length: MemoryLayout<Params>.stride, index: 2)
            let threads = min(256, e.pipeline.maxTotalThreadsPerThreadgroup)
            encoder.dispatchThreads(MTLSize(width: count, height: 1, depth: 1),
                                    threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
            encoder.endEncoding()
            command.commit()
            command.waitUntilCompleted()
            guard command.status == .completed else { return false }
            memcpy(ptr, output.contents(), length)
            start += rows
        }
        return true
    }
}
