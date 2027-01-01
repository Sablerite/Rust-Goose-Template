use std::collections::HashSet;

use winit::event::{MouseButton, WindowEvent};
use winit::keyboard::{KeyCode, PhysicalKey};

/// What the player is doing. Keys go by position, so WASD works on every layout.
#[derive(Default)]
pub struct Input {
    held: HashSet<KeyCode>,
    pressed: HashSet<KeyCode>,
    buttons: HashSet<MouseButton>,
    clicked: HashSet<MouseButton>,
    mouse: [f32; 2],
}

#[allow(dead_code)]
impl Input {
    pub fn held(&self, key: KeyCode) -> bool {
        self.held.contains(&key)
    }

    /// True for one step after the key goes down.
    pub fn pressed(&self, key: KeyCode) -> bool {
        self.pressed.contains(&key)
    }

    pub fn button(&self, button: MouseButton) -> bool {
        self.buttons.contains(&button)
    }

    /// True for one step after the button goes down.
    pub fn clicked(&self, button: MouseButton) -> bool {
        self.clicked.contains(&button)
    }

    /// The pointer, in pixels from the top left of the window.
    pub fn mouse(&self) -> [f32; 2] {
        self.mouse
    }

    pub fn handle(&mut self, event: &WindowEvent) {
        match event {
            WindowEvent::KeyboardInput { event, .. } => {
                let PhysicalKey::Code(key) = event.physical_key else {
                    return;
                };
                if !event.state.is_pressed() {
                    self.held.remove(&key);
                } else if self.held.insert(key) {
                    self.pressed.insert(key);
                }
            }
            WindowEvent::MouseInput { state, button, .. } => {
                if !state.is_pressed() {
                    self.buttons.remove(button);
                } else if self.buttons.insert(*button) {
                    self.clicked.insert(*button);
                }
            }
            WindowEvent::CursorMoved { position, .. } => {
                self.mouse = [position.x as f32, position.y as f32];
            }
            WindowEvent::Focused(false) => {
                self.held.clear();
                self.buttons.clear();
            }
            _ => {}
        }
    }

    pub fn end_step(&mut self) {
        self.pressed.clear();
        self.clicked.clear();
    }
}
