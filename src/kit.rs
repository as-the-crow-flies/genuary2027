//! Small helpers for the plain `wgpu` a sketch writes. Each is a few lines: read them,
//! and write the long form when a sketch needs something else.

use wgpu::util::DeviceExt;

use crate::{Context, ARTBOARD_FORMAT};

/// A path next to the file that calls it: `ctx.shader(here!("render.wgsl"))` in
/// `days/07/main.rs` is `days/07/render.wgsl`.
#[macro_export]
macro_rules! here {
    ($file:literal) => {
        $crate::kit_here(file!(), $file)
    };
}

#[doc(hidden)]
pub fn kit_here(source: &str, file: &str) -> String {
    let source = source.replace('\\', "/");
    // `file!()` may be `src/../days/07/main.rs`, or absolute: keep from the folder on.
    let source = ["days/", "templates/"]
        .iter()
        .filter_map(|dir| source.rfind(dir).map(|i| &source[i..]))
        .next()
        .unwrap_or(&source);
    let dir = source.rsplit_once('/').map_or("", |(dir, _)| dir);
    format!("{dir}/{file}")
}

/// A texture and the view of all of it.
pub struct Texture {
    pub texture: wgpu::Texture,
    pub view: wgpu::TextureView,
}

/// Something a bind group can hold: `(1, buffer.res())`.
pub trait Resource {
    fn res(&self) -> wgpu::BindingResource<'_>;
}

impl Resource for wgpu::Buffer {
    fn res(&self) -> wgpu::BindingResource<'_> {
        self.as_entire_binding()
    }
}

impl Resource for wgpu::TextureView {
    fn res(&self) -> wgpu::BindingResource<'_> {
        wgpu::BindingResource::TextureView(self)
    }
}

impl Resource for Texture {
    fn res(&self) -> wgpu::BindingResource<'_> {
        wgpu::BindingResource::TextureView(&self.view)
    }
}

impl Resource for wgpu::Sampler {
    fn res(&self) -> wgpu::BindingResource<'_> {
        wgpu::BindingResource::Sampler(self)
    }
}

impl Context {
    /// A render pipeline from `vs` and `fs` in `module`, drawing into the artboard. No vertex
    /// buffers: the vertex shader makes its vertices from `vertex_index` and `instance_index`
    /// (`use fullscreen;` for one triangle over everything). The layout comes from the shader.
    pub fn render_pipeline(&self, module: &wgpu::ShaderModule, blend: Option<wgpu::BlendState>) -> wgpu::RenderPipeline {
        self.device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: None,
            layout: None,
            vertex: wgpu::VertexState {
                module,
                entry_point: Some("vs"),
                buffers: &[],
                compilation_options: Default::default(),
            },
            primitive: Default::default(),
            depth_stencil: None,
            multisample: Default::default(),
            fragment: Some(wgpu::FragmentState {
                module,
                entry_point: Some("fs"),
                targets: &[Some(wgpu::ColorTargetState {
                    format: ARTBOARD_FORMAT,
                    blend,
                    write_mask: wgpu::ColorWrites::ALL,
                })],
                compilation_options: Default::default(),
            }),
            multiview_mask: None,
            cache: None,
        })
    }

    /// A compute pipeline for one entry point. The layout comes from the shader.
    pub fn compute_pipeline(&self, module: &wgpu::ShaderModule, entry: &str) -> wgpu::ComputePipeline {
        self.device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
            label: Some(entry),
            layout: None,
            module,
            entry_point: Some(entry),
            compilation_options: Default::default(),
            cache: None,
        })
    }

    /// A bind group of `(binding, resource)`. A layout from the shader only has the bindings
    /// that the entry point uses: list exactly those.
    pub fn bind(&self, layout: &wgpu::BindGroupLayout, entries: &[(u32, wgpu::BindingResource<'_>)]) -> wgpu::BindGroup {
        let entries: Vec<_> = entries
            .iter()
            .map(|(binding, resource)| wgpu::BindGroupEntry {
                binding: *binding,
                resource: resource.clone(),
            })
            .collect();
        self.device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: None,
            layout,
            entries: &entries,
        })
    }

    /// A storage buffer of `bytes`, zeroed. Also a vertex and copy buffer.
    pub fn storage(&self, bytes: u64) -> wgpu::Buffer {
        self.device.create_buffer(&wgpu::BufferDescriptor {
            label: None,
            size: bytes,
            usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::COPY_SRC,
            mapped_at_creation: false,
        })
    }

    /// A storage buffer holding `data`.
    pub fn storage_from<T: bytemuck::Pod>(&self, data: &[T]) -> wgpu::Buffer {
        self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: None,
            contents: bytemuck::cast_slice(data),
            usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::VERTEX | wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::COPY_SRC,
        })
    }

    /// A uniform buffer holding `value`; update it with `ctx.queue.write_buffer`.
    pub fn uniform<T: bytemuck::Pod>(&self, value: &T) -> wgpu::Buffer {
        self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: None,
            contents: bytemuck::bytes_of(value),
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        })
    }

    /// A 2D texture that shaders can sample, write from compute and render into.
    /// `rgba16float` (the default choice) can do all three on every device.
    pub fn texture(&self, size: [u32; 2], format: wgpu::TextureFormat) -> Texture {
        texture(&self.device, size, format, usage(format))
    }

    /// Bilinear and clamped (`linear`), or nearest.
    pub fn sampler(&self, linear: bool) -> wgpu::Sampler {
        let filter = if linear { wgpu::FilterMode::Linear } else { wgpu::FilterMode::Nearest };
        self.device.create_sampler(&wgpu::SamplerDescriptor {
            mag_filter: filter,
            min_filter: filter,
            ..Default::default()
        })
    }

    /// Workgroups to cover the artboard with `tile` × `tile` invocations each.
    pub fn groups(&self, tile: u32) -> [u32; 3] {
        let [width, height] = self.config.size;
        [width.div_ceil(tile), height.div_ceil(tile), 1]
    }
}

/// A render pass into `target`; `clear` it to a colour, or keep what is there (`None`).
pub fn pass<'a>(encoder: &'a mut wgpu::CommandEncoder, target: &'a wgpu::TextureView, clear: Option<[f64; 4]>) -> wgpu::RenderPass<'a> {
    let load = match clear {
        Some([r, g, b, a]) => wgpu::LoadOp::Clear(wgpu::Color { r, g, b, a }),
        None => wgpu::LoadOp::Load,
    };
    encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
        label: None,
        color_attachments: &[Some(wgpu::RenderPassColorAttachment {
            view: target,
            depth_slice: None,
            resolve_target: None,
            ops: wgpu::Operations {
                load,
                store: wgpu::StoreOp::Store,
            },
        })],
        ..Default::default()
    })
}

/// One compute dispatch.
pub fn dispatch(encoder: &mut wgpu::CommandEncoder, pipeline: &wgpu::ComputePipeline, group: &wgpu::BindGroup, groups: [u32; 3]) {
    let mut pass = encoder.begin_compute_pass(&Default::default());
    pass.set_pipeline(pipeline);
    pass.set_bind_group(0, group, &[]);
    pass.dispatch_workgroups(groups[0], groups[1], groups[2]);
}

/// Two of something, for simulations that read one and write the other.
///
/// ```ignore
/// let groups = state.pairs(|read, write| ctx.bind(..., &[(1, read.res()), (2, write.res())]));
/// dispatch(encoder, &step, &groups[state.index()], ctx.groups(8));
/// state.swap();
/// ```
pub struct PingPong<T> {
    pub items: [T; 2],
    index: usize,
}

impl<T> PingPong<T> {
    pub fn new(make: impl Fn() -> T) -> Self {
        Self {
            items: [make(), make()],
            index: 0,
        }
    }

    /// Which one is read now: 0 or 1. Index arrays made by [`Self::pairs`] with it.
    pub fn index(&self) -> usize {
        self.index
    }

    pub fn read(&self) -> &T {
        &self.items[self.index]
    }

    pub fn write(&self) -> &T {
        &self.items[1 - self.index]
    }

    pub fn swap(&mut self) {
        self.index = 1 - self.index;
    }

    /// `f(read, write)` for both ways round: `[f(a, b), f(b, a)]`.
    pub fn pairs<U>(&self, f: impl Fn(&T, &T) -> U) -> [U; 2] {
        let [a, b] = &self.items;
        [f(a, b), f(b, a)]
    }
}

pub(crate) fn usage(format: wgpu::TextureFormat) -> wgpu::TextureUsages {
    let mut usage = wgpu::TextureUsages::TEXTURE_BINDING
        | wgpu::TextureUsages::RENDER_ATTACHMENT
        | wgpu::TextureUsages::COPY_SRC
        | wgpu::TextureUsages::COPY_DST;
    if format == ARTBOARD_FORMAT || format == wgpu::TextureFormat::Rgba8Unorm || format == wgpu::TextureFormat::R32Float {
        usage |= wgpu::TextureUsages::STORAGE_BINDING;
    }
    usage
}

pub(crate) fn texture(device: &wgpu::Device, [width, height]: [u32; 2], format: wgpu::TextureFormat, usage: wgpu::TextureUsages) -> Texture {
    let texture = device.create_texture(&wgpu::TextureDescriptor {
        label: None,
        size: wgpu::Extent3d {
            width,
            height,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format,
        usage,
        view_formats: &[],
        texture_binding_view_dimension: None,
    });
    let view = texture.create_view(&Default::default());
    Texture { texture, view }
}
