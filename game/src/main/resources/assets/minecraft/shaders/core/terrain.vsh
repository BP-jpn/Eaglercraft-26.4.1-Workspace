#include <minecraft:fog.glsl>
#include <minecraft:globals.glsl>
#include <minecraft:projection.glsl>
#include <minecraft:sample_lightmap.glsl>
#include <minecraft:terrainglobals.glsl>
#ifndef MULTIDRAW_TERRAIN
    #include <minecraft:chunksection.glsl>
#endif

#ifdef MULTIDRAW_TERRAIN
EAGLER_IN(0, ivec3, ChunkPosition)
EAGLER_IN(1, float, ChunkVisibility)
EAGLER_IN(2, ivec2, BufferStartOffsets)
#endif

#ifndef OIT_ALPHA_ONLY
uniform sampler2D Sampler2;
#endif

uniform highp usampler2D TerrainVertexBuffer;

EAGLER_OUT(float, sphericalVertexDistance)
EAGLER_OUT(float, cylindricalVertexDistance)
EAGLER_OUT(vec4, vertexColor)
EAGLER_OUT(vec2, texCoord0)
EAGLER_OUT(float, chunkVisibility)

vec3 unpackPosition(int packed) {
    return vec3(float((packed & 0xFF) - 7), float(((packed >> 8) & 0xFF) - 7), float(((packed >> 16) & 0xFF) - 7)) / 15.0f;
}

struct VertexData {
    vec3 position;
    vec4 color;
    vec2 UV0;
    vec2 UV2;
};

// The host sizes RGBA32UI terrain/cloud texel heaps with a fixed 1024 row width
// (8 MiB heap = 524288 texels, so only 512 rows are used) and enforces this in
// bindTexelBuffer. Use fixed shift/mask constants and wrap every texel index to
// its true row/column, so the second texel of a pair wraps to the next row when
// it lands on a row boundary. Terrain heap allocations are only 16-byte aligned
// (one RGBA32UI texel), so a face or baked-quad corner can start on the last
// texel of a row.
const int EAGLER_TERRAIN_ROW_SHIFT = 10;
const int EAGLER_TERRAIN_ROW_MASK = 1023;

ivec2 texelRowCoord(int index) {
    return ivec2(index & EAGLER_TERRAIN_ROW_MASK, index >> EAGLER_TERRAIN_ROW_SHIFT);
}

VertexData decodeVertex(usampler2D vertexBuffer, ivec2 vertexBufferOffsets, int vertexID) {
    int faceID = vertexID >> 2; // gl_VertexIndex / 4
    int cornerID = vertexID & 3; // gl_VertexIndex % 4

    int startOffset = vertexBufferOffsets.x + faceID * PER_FACE_INCREMENT;
    int startNext = startOffset + 1;
    uvec4 packedData1 = texelFetch(vertexBuffer, texelRowCoord(startOffset), 0);
    uvec4 packedData2 = texelFetch(vertexBuffer, texelRowCoord(startNext), 0);

    int posPacked = int(packedData1.x);
    uint colorPacked = packedData1.y;
    int bakedQuadIndex = int(packedData2.y);

    uint brightnessPacked = packedData1.z;
    uint brightnessUint = (brightnessPacked >> (8u * uint(cornerID))) & 0xFFu;

    uint lightCoordUint = ((cornerID >> 1) == 1) ? packedData2.r : packedData1.w;
    lightCoordUint = (lightCoordUint >> (16u * (uint(cornerID) & 1u))) & 0xFFFFu;
    vec2 UV2 = vec2(float(lightCoordUint & 0xFFu), float((lightCoordUint >> 8u) & 0xFFu)) * (1.0 / 255.0);

    int bakedQuadBufferIndex = vertexBufferOffsets.y + (bakedQuadIndex * PER_BAKED_FACE_INCREMENT) + cornerID * PER_BAKED_FACE_VERTEX_INCREMENT;
    int bakedNext = bakedQuadBufferIndex + 1;
    vec4 bakedPackedData1 = uintBitsToFloat(texelFetch(vertexBuffer, texelRowCoord(bakedQuadBufferIndex), 0));
    float uv0V = uintBitsToFloat(texelFetch(vertexBuffer, texelRowCoord(bakedNext), 0).r);

    vec3 position = unpackPosition(posPacked) + bakedPackedData1.xyz;
    // Scale RGB by color * brightness, but keep alpha at 1.0 so cutout
    // blocks pass the alpha test and translucent terrain stays visible.
    vec4 color = vec4(
        vec3(
            float((colorPacked >> 8u) & 0xFFu),
            float((colorPacked >> 16u) & 0xFFu),
            float((colorPacked >> 24u) & 0xFFu)
        ) * (float(brightnessUint) * (1.0 / 65025.0)),
        1.0
    );
    vec2 UV0 = vec2(bakedPackedData1.w, uv0V);

    return VertexData(position, color, UV0, UV2);
}

void main() {
    VertexData vertexData = decodeVertex(TerrainVertexBuffer, BufferStartOffsets, gl_VertexID);

    vec3 pos = vertexData.position + vec3(ChunkPosition - CameraBlockPos) + CameraOffset;
    EAGLER_VERT_POSITION = ProjMat * ModelViewMat * vec4(pos, 1.0);

    float sphericalDistance = length(pos);
    sphericalVertexDistance = sphericalDistance;
    cylindricalVertexDistance = max(length(pos.xz), abs(pos.y));
    #ifndef OIT_ALPHA_ONLY
    vertexColor = vertexData.color * sample_lightmap(Sampler2, vertexData.UV2);
    #else
    vertexColor = vertexData.color;
    #endif
    texCoord0 = vertexData.UV0;

    const float chunkFullyVisibleRange = 16.0;
    chunkVisibility = mix(1.0, ChunkVisibility, clamp((sphericalDistance - chunkFullyVisibleRange) * 0.0625, 0.0, 1.0));
}
