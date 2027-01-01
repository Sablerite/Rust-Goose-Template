//! The window and the main loop. The game itself is in `game.rs`.

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod game;
mod gfx;
mod input;

use std::sync::Arc;
use std::time::{Duration, Instant};

use winit::application::ApplicationHandler;
use winit::event::WindowEvent;
use winit::event_loop::{ActiveEventLoop, EventLoop};
use winit::window::{Window, WindowId};

/// The game advances in steps of this length, however fast the screen is.
const STEP: Duration = Duration::from_nanos(1_000_000_000 / 120);
/// After a long pause, catch up by at most this much.
const MAX_CATCH_UP: Duration = Duration::from_millis(100);

struct Running {
    window: Arc<Window>,
    gfx: gfx::Gfx,
    input: input::Input,
    game: game::Game,
    last: Instant,
    behind: Duration,
}

#[derive(Default)]
struct App(Option<Running>);

impl ApplicationHandler for App {
    fn resumed(&mut self, event_loop: &ActiveEventLoop) {
        if self.0.is_some() {
            return;
        }
        let attributes = Window::default_attributes().with_title("rgt-app");
        let window = Arc::new(event_loop.create_window(attributes).expect("no window"));
        self.0 = Some(Running {
            gfx: gfx::Gfx::new(window.clone()),
            input: input::Input::default(),
            game: game::Game::new(),
            last: Instant::now(),
            behind: Duration::ZERO,
            window,
        });
    }

    fn window_event(&mut self, event_loop: &ActiveEventLoop, _: WindowId, event: WindowEvent) {
        let Some(run) = &mut self.0 else { return };
        run.input.handle(&event);
        match event {
            WindowEvent::CloseRequested => event_loop.exit(),
            WindowEvent::Resized(size) => run.gfx.resize(size.width, size.height),
            WindowEvent::RedrawRequested => run.frame(),
            _ => {}
        }
    }

    fn about_to_wait(&mut self, _: &ActiveEventLoop) {
        if let Some(run) = &self.0 {
            run.window.request_redraw();
        }
    }
}

impl Running {
    fn frame(&mut self) {
        let now = Instant::now();
        self.behind = (self.behind + (now - self.last)).min(MAX_CATCH_UP);
        self.last = now;
        while self.behind >= STEP {
            self.game.update(&self.input, STEP.as_secs_f32());
            self.input.end_step();
            self.behind -= STEP;
        }
        let between = self.behind.as_secs_f32() / STEP.as_secs_f32();
        self.game.draw(&mut self.gfx, between);
        self.gfx.present();
    }
}

fn main() {
    let event_loop = EventLoop::new().expect("no event loop");
    event_loop
        .run_app(&mut App::default())
        .expect("the event loop failed");
}
