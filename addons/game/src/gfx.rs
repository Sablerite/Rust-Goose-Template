//! Draws coloured rectangles, all of a frame's in one call to the GPU.
//!
//! In a debug build, `rect.wgsl` reloads when you save it. If it is broken, the
//! background turns red, the terminal shows the line, and the last version that
//! worked keeps drawing.

use std::sync::Arc;
use std::time::Duration;
#[cfg(debug_assertions)]
use std::time::SystemTime;

use wgpu::CurrentSurfaceTexture as Next;
use winit::window::Window;

/// In pixels from the top left of the window. Colours are linear, 0 to 1.
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
    pub color: [f32; 4],
}

const TITLE: &str = "rgt-app";
const SHADER: &str = "src/rect.wgsl";
const BACKGROUND: wgpu::Color = wgpu::Color {
    r: 0.03,
    g: 0.05,
    b: 0.1,
    a: 1.0,
};
const BROKEN: wgpu::Color = wgpu::Color {
    r: 0.3,
    g: 0.0,
    b: 0.0,
    a: 1.0,
};

pub struct Gfx {
    window: Arc<Window>,
    instance: wgpu::Instance,
    surface: wgpu::Surface<'static>,
    device: wgpu::Device,
    queue: wgpu::Queue,
    config: wgpu::SurfaceConfiguration,
    /// None until the shader has worked once.
    pipeline: Option<(wgpu::RenderPipeline, wgpu::BindGroup)>,
    background: wgpu::Color,
    #[cfg(debug_assertions)]
    shader_saved: Option<SystemTime>,
    screen: wgpu::Buffer,
    rects: Vec<[f32; 8]>,
    buffer: wgpu::Buffer,
}

fn rect_buffer(device: &wgpu::Device, bytes: u64) -> wgpu::Buffer {
    device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("rects"),
        size: bytes,
        usage: wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    })
}

/// Builds everything that depends on the shader, or says what is wrong with it.
fn build(
    device: &wgpu::Device,
    format: wgpu::TextureFormat,
    screen: &wgpu::Buffer,
    source: &str,
) -> Result<(wgpu::RenderPipeline, wgpu::BindGroup), String> {
    let errors = device.push_error_scope(wgpu::ErrorFilter::Validation);
    let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
        label: Some(SHADER),
        source: wgpu::ShaderSource::Wgsl(source.into()),
    });
    let pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
        label: Some("rects"),
        layout: None,
        vertex: wgpu::VertexState {
            module: &shader,
            entry_point: None,
            compilation_options: Default::default(),
            buffers: &[Some(wgpu::VertexBufferLayout {
                array_stride: size_of::<[f32; 8]>() as u64,
                step_mode: wgpu::VertexStepMode::Instance,
                attributes: &wgpu::vertex_attr_array![0 => Float32x4, 1 => Float32x4],
            })],
        },
        primitive: wgpu::PrimitiveState {
            topology: wgpu::PrimitiveTopology::TriangleStrip,
            ..Default::default()
        },
        depth_stencil: None,
        multisample: Default::default(),
        fragment: Some(wgpu::FragmentState {
            module: &shader,
            entry_point: None,
            compilation_options: Default::default(),
            targets: &[Some(wgpu::ColorTargetState {
                format,
                blend: Some(wgpu::BlendState::ALPHA_BLENDING),
                write_mask: wgpu::ColorWrites::ALL,
            })],
        }),
        multiview_mask: None,
        cache: None,
    });
    let bindings = device.create_bind_group(&wgpu::BindGroupDescriptor {
        label: None,
        layout: &pipeline.get_bind_group_layout(0),
        entries: &[wgpu::BindGroupEntry {
            binding: 0,
            resource: screen.as_entire_binding(),
        }],
    });
    let Some(error) = pollster::block_on(errors.pop()) else {
        return Ok((pipeline, bindings));
    };
    let lines: Vec<String> = pollster::block_on(shader.get_compilation_info())
        .messages
        .into_iter()
        .map(|m| match m.location {
            Some(at) => format!(
                "{SHADER}:{}:{}: {}",
                at.line_number,
                at.line_position,
                m.message.trim()
            ),
            None => m.message,
        })
        .collect();
    Err(if lines.is_empty() {
        error.to_string()
    } else {
        lines.join("\n")
    })
}

impl Gfx {
    pub fn new(window: Arc<Window>) -> Self {
        let size = window.inner_size();
        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor::new_without_display_handle());
        let surface = instance
            .create_surface(window.clone())
            .expect("no drawing surface");
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: Some(&surface),
            ..Default::default()
        }))
        .expect("no usable graphics card");
        let (device, queue) =
            pollster::block_on(adapter.request_device(&wgpu::DeviceDescriptor::default()))
                .expect("the graphics card refused to start");

        let mut config = surface
            .get_default_config(&adapter, size.width.max(1), size.height.max(1))
            .expect("the graphics card cannot draw to this window");
        config.format = config.format.add_srgb_suffix();
        let formats = surface.get_capabilities(&adapter).formats;
        if !formats.contains(&config.format) {
            config.format = formats[0];
        }
        surface.configure(&device, &config);

        let screen = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("screen size"),
            size: 16,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });
        let buffer = rect_buffer(&device, 32 * 1024);
        let mut gfx = Self {
            window,
            instance,
            surface,
            device,
            queue,
            config,
            pipeline: None,
            background: BACKGROUND,
            #[cfg(debug_assertions)]
            shader_saved: None,
            screen,
            rects: Vec::new(),
            buffer,
        };
        gfx.use_shader(include_str!("rect.wgsl"));
        gfx
    }

    fn use_shader(&mut self, source: &str) {
        match build(&self.device, self.config.format, &self.screen, source) {
            Ok(pipeline) => {
                self.pipeline = Some(pipeline);
                self.background = BACKGROUND;
                self.window.set_title(TITLE);
            }
            Err(problem) => {
                eprintln!("\n{problem}");
                self.background = BROKEN;
                self.window
                    .set_title(&format!("{SHADER} is broken, see the terminal"));
            }
        }
    }

    #[cfg(debug_assertions)]
    fn reload_shader(&mut self) {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/src/rect.wgsl");
        let saved = std::fs::metadata(path)
            .and_then(|file| file.modified())
            .ok();
        if saved.is_none() || saved == self.shader_saved {
            return;
        }
        // An editor may still be writing; then the next frame tries again.
        if let Ok(source) = std::fs::read_to_string(path)
            && !source.is_empty()
        {
            self.shader_saved = saved;
            self.use_shader(&source);
        }
    }

    pub fn resize(&mut self, width: u32, height: u32) {
        // A minimized window has no size, and nothing to draw on.
        if width > 0 && height > 0 {
            (self.config.width, self.config.height) = (width, height);
            self.surface.configure(&self.device, &self.config);
        }
    }

    pub fn rect(&mut self, r: Rect) {
        let [red, green, blue, alpha] = r.color;
        self.rects
            .push([r.x, r.y, r.w, r.h, red, green, blue, alpha]);
    }

    /// Shows everything drawn since the last call.
    pub fn present(&mut self) {
        #[cfg(debug_assertions)]
        self.reload_shader();
        let frame = match self.surface.get_current_texture() {
            Next::Success(frame) | Next::Suboptimal(frame) => frame,
            other => {
                if matches!(other, Next::Lost) {
                    self.surface = self
                        .instance
                        .create_surface(self.window.clone())
                        .expect("no drawing surface");
                }
                if matches!(other, Next::Lost | Next::Outdated) {
                    self.surface.configure(&self.device, &self.config);
                }
                self.rects.clear();
                // Nothing is visible, so nothing else slows the loop down.
                std::thread::sleep(Duration::from_millis(10));
                return;
            }
        };
        let screen = [
            self.config.width as f32,
            self.config.height as f32,
            0.0,
            0.0,
        ];
        self.queue
            .write_buffer(&self.screen, 0, bytemuck::cast_slice(&screen));
        let bytes: &[u8] = bytemuck::cast_slice(&self.rects);
        if bytes.len() as u64 > self.buffer.size() {
            self.buffer = rect_buffer(&self.device, (bytes.len() as u64).next_power_of_two());
        }
        self.queue.write_buffer(&self.buffer, 0, bytes);

        let view = frame.texture.create_view(&Default::default());
        let mut encoder = self.device.create_command_encoder(&Default::default());
        {
            let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &view,
                    depth_slice: None,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(self.background),
                        store: wgpu::StoreOp::Store,
                    },
                })],
                ..Default::default()
            });
            if let Some((pipeline, bindings)) = &self.pipeline {
                pass.set_pipeline(pipeline);
                pass.set_bind_group(0, bindings, &[]);
                pass.set_vertex_buffer(0, self.buffer.slice(..));
                pass.draw(0..4, 0..self.rects.len() as u32);
            }
        }
        self.queue.submit([encoder.finish()]);
        self.queue.present(frame);
        self.rects.clear();
    }
}
