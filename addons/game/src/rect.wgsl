struct Corner {
    @builtin(position) position: vec4f,
    @location(0) color: vec4f,
}

@group(0) @binding(0) var<uniform> screen: vec4f;

@vertex
fn vertex(@builtin(vertex_index) i: u32, @location(0) rect: vec4f, @location(1) color: vec4f) -> Corner {
    let corner = vec2f(f32(i & 1u), f32(i >> 1u));
    let at = (rect.xy + corner * rect.zw) / screen.xy;
    return Corner(vec4f(at.x * 2.0 - 1.0, 1.0 - at.y * 2.0, 0.0, 1.0), color);
}

@fragment
fn fragment(in: Corner) -> @location(0) vec4f {
    return in.color;
}
