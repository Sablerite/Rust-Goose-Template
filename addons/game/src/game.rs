use winit::keyboard::KeyCode;

use crate::gfx::{Gfx, Rect};
use crate::input::Input;

/// Pixels per second.
const SPEED: f32 = 400.0;

pub struct Game {
    at: [f32; 2],
    before: [f32; 2],
}

impl Game {
    pub fn new() -> Self {
        Self {
            at: [100.0; 2],
            before: [100.0; 2],
        }
    }

    /// Advances the game by `dt` seconds. `dt` is always the same.
    pub fn update(&mut self, input: &Input, dt: f32) {
        let axis = |less, more| f32::from(input.held(more)) - f32::from(input.held(less));
        self.before = self.at;
        self.at[0] += axis(KeyCode::KeyA, KeyCode::KeyD) * SPEED * dt;
        self.at[1] += axis(KeyCode::KeyW, KeyCode::KeyS) * SPEED * dt;
    }

    /// Draws one frame, `between` (0 to 1) of the way from the last step to the next.
    pub fn draw(&self, gfx: &mut Gfx, between: f32) {
        let [x, y] = [0, 1].map(|i| self.before[i] + (self.at[i] - self.before[i]) * between);
        gfx.rect(Rect {
            x,
            y,
            w: 64.0,
            h: 64.0,
            color: [1.0, 0.6, 0.1, 1.0],
        });
    }
}
