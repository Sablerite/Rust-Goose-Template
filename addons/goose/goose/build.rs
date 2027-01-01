//! Compiles `lib.goose` to C, adds a wrapper around each export that catches
//! failed Goose checks, and writes the Rust side to match.
//!
//! Optional settings: `GOOSE` (path to goose), `GOOSE_STACK_RESERVE` (address
//! space per Goose data stack, such as `8G`; the default is 2G), `LIBCLANG_PATH`.

use std::fmt::Write as _;
use std::path::{Path, PathBuf};
use std::process::{Command, exit};
use std::{env, fs};

const OLDEST_GOOSE: (u32, u32) = (2026, 8);
const LLVM: &str = r"C:\Program Files\LLVM\bin";

fn main() {
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let target = env::var("TARGET").unwrap();
    let goose = find_goose();
    println!("cargo::rerun-if-changed=.");
    println!("cargo::rerun-if-changed={}", goose.display());
    for name in ["GOOSE", "GOOSE_STACK_RESERVE", "LIBCLANG_PATH"] {
        println!("cargo::rerun-if-env-changed={name}");
    }
    check_version(&goose);

    let debug = env::var("PROFILE").unwrap() == "debug";
    let (c_file, header) = (out.join("lib.c"), out.join("lib.h"));
    run_goose(&goose, &c_file, &header, debug);

    let exports = read_exports(&strip_comments(&read(Path::new("lib.goose"))));
    let prototypes = read_prototypes(&read(&header));
    for name in prototypes.iter().map(|p| &p.name) {
        if !exports.iter().any(|e| e.c_name == *name) {
            fail(&format!(
                "`export fn` for {name} must be written in lib.goose itself"
            ));
        }
    }
    let (wrappers, declarations, methods) = wrap(&exports, &prototypes);

    let mut c = contain_failures(&read(&c_file));
    if !debug {
        // Error messages name the source file; leave this computer's folders out.
        let here = env::var("CARGO_MANIFEST_DIR").unwrap().replace('\\', "/");
        c = c.replace(&format!("{here}/"), "");
    }
    write(&c_file, &(c + START + &wrappers));
    let rust_header = out.join("rust.h");
    write(&rust_header, &format!("#include \"lib.h\"\n{declarations}"));
    write(&out.join("methods.rs"), &methods);
    bind(&rust_header, &out.join("ffi.rs"), &target);
    compile(&c_file, &target, debug);
}

fn fail(message: &str) -> ! {
    println!("cargo::error={message}");
    exit(1);
}

fn read(path: &Path) -> String {
    fs::read_to_string(path).unwrap_or_else(|e| fail(&format!("{}: {e}", path.display())))
}

fn write(path: &Path, text: &str) {
    fs::write(path, text).unwrap_or_else(|e| fail(&format!("{}: {e}", path.display())));
}

fn on_path(name: &str) -> Option<PathBuf> {
    let file = format!("{name}{}", env::consts::EXE_SUFFIX);
    env::split_paths(&env::var_os("PATH")?)
        .map(|d| d.join(&file))
        .find(|p| p.is_file())
}

fn find_goose() -> PathBuf {
    let installed = || {
        let local = PathBuf::from(env::var_os("LOCALAPPDATA")?);
        Some(local.join(r"Programs\goose\goose.exe")).filter(|p| p.is_file())
    };
    env::var_os("GOOSE")
        .map(PathBuf::from)
        .or_else(|| on_path("goose"))
        .or_else(installed)
        .unwrap_or_else(|| {
            fail("Goose is not installed: https://github.com/aardappel/goose/releases")
        })
}

fn check_version(goose: &Path) {
    let output = Command::new(goose).arg("version").output();
    let text = match &output {
        Ok(o) => String::from_utf8_lossy(&o.stdout),
        Err(e) => fail(&format!("could not run {}: {e}", goose.display())),
    };
    let number = text
        .split_whitespace()
        .find_map(|w| w.strip_prefix('v'))
        .unwrap_or("");
    let mut parts = number.split('.').map(|n| n.parse().unwrap_or(0));
    let found = (parts.next().unwrap_or(0), parts.next().unwrap_or(0));
    if found < OLDEST_GOOSE {
        let (year, release) = OLDEST_GOOSE;
        fail(&format!(
            "Goose {number} is too old, this project needs {year}.{release} or newer: \
             https://github.com/aardappel/goose/releases"
        ));
    }
}

fn run_goose(goose: &Path, c_file: &Path, header: &Path, debug: bool) {
    let mut cmd = Command::new(goose);
    cmd.args(["--standalone", "--offline", "--color", "never", "--header"]);
    cmd.arg(header).arg("-o").arg(c_file);
    if debug {
        cmd.arg("-g");
    }
    if let Ok(size) = env::var("GOOSE_STACK_RESERVE") {
        cmd.args(["--stack-reserve", &size]);
    }
    let root = Path::new(&env::var_os("CARGO_MANIFEST_DIR").unwrap()).join("lib.goose");
    let output = cmd
        .arg(root)
        .output()
        .unwrap_or_else(|e| fail(&format!("goose: {e}")));
    let messages = String::from_utf8_lossy(&output.stderr);
    for line in messages.lines() {
        if line.contains(": error:") {
            println!("cargo::error={line}");
        } else if line.contains(": warning:") {
            println!("cargo::warning={line}");
        }
    }
    if !output.status.success() {
        eprintln!("{messages}");
        fail("the Goose code does not compile");
    }
}

// ---- Catching failed checks ------------------------------------------------

/// Goose can already catch a failure in a worker thread, through `gs_contain`.
/// The wrappers use the same mechanism on the calling thread. Two edits keep
/// `par for` parallel meanwhile: a failure inside one cannot be caught, because
/// its other threads are still running.
fn contain_failures(c: &str) -> String {
    let edits = [
        (
            "static GS_TLS gs_contained *gs_contain;",
            "static GS_TLS gs_contained *gs_contain;\nstatic GS_TLS int gs_inpar;\nstatic GS_TLS int rust_call;",
        ),
        (
            "    if (gs_contain) {\n        memmove(",
            "    if (gs_contain && !(rust_call && gs_inpar)) {\n        memmove(",
        ),
        (
            "if (gs_inpar || gs_contain ||",
            "if (gs_inpar || (gs_contain && !rust_call) ||",
        ),
    ];
    let parallel = c.contains("gs_par_chunks(int64_t lo");
    if edits.iter().all(|(old, _)| c.matches(old).count() == 1) {
        return edits
            .iter()
            .fold(c.to_owned(), |c, (old, new)| c.replace(old, new));
    }
    if parallel {
        println!("cargo::warning=this Goose release changed inside: `par for` runs on one thread");
    }
    c.replacen(
        edits[0].0,
        "static GS_TLS gs_contained *gs_contain;\nstatic GS_TLS int rust_call;",
        1,
    )
}

const START: &str = r#"
static char *rust_argv[] = { "goose", NULL };
void rust_goose_start(void) { goose_init(1, rust_argv); }
void rust_goose_free(uint8_t *message) { free(message); }
static uint8_t *rust_failed(gs_contained *c, int64_t *len) {
    gs_contain = NULL;
    rust_call = 0;
    *len = c->len;
    goose_exit();
    rust_goose_start();
    return c->msg;
}
"#;

// ---- Reading the exports ---------------------------------------------------

struct Export {
    name: String,
    c_name: String,
    params: Vec<(String, String)>,
    result: String,
}

struct Prototype {
    name: String,
    result: String,
    params: Vec<String>,
}

fn strip_comments(text: &str) -> String {
    text.lines()
        .map(|l| l.split("//").next().unwrap_or(""))
        .collect::<Vec<_>>()
        .join("\n")
}

/// Every `export ["c_name"] fn name(params) -> result {` in the source.
fn read_exports(text: &str) -> Vec<Export> {
    let mut exports = Vec::new();
    for (at, _) in text.match_indices("export") {
        let word = |c: char| c.is_alphanumeric() || c == '_';
        let rest = &text[at + 6..];
        if text[..at].ends_with(word) || rest.starts_with(word) {
            continue;
        }
        let Some((head, rest)) = rest.split_once('(') else {
            continue;
        };
        let Some((quoted, name)) = head.rsplit_once("fn ") else {
            continue;
        };
        let Some((params, rest)) = rest.split_once(')') else {
            continue;
        };
        let Some((result, _)) = rest.split_once('{') else {
            continue;
        };
        let name = name.trim().to_owned();
        exports.push(Export {
            c_name: quoted.split('"').nth(1).unwrap_or(&name).to_owned(),
            params: params
                .split(',')
                .filter_map(|p| p.split_once(':'))
                .map(|(n, t)| {
                    (
                        n.trim().to_owned(),
                        t.split_whitespace().collect::<Vec<_>>().join(" "),
                    )
                })
                .collect(),
            result: result.trim().trim_start_matches("->").trim().to_owned(),
            name,
        });
    }
    exports
}

/// The functions Goose declared in the header, apart from its own two.
fn read_prototypes(header: &str) -> Vec<Prototype> {
    let declared = header.split("void goose_exit(void);").nth(1).unwrap_or("");
    declared
        .lines()
        .filter_map(|line| {
            let (head, params) = line.trim().strip_suffix(");")?.split_once('(')?;
            let at = head.rfind([' ', '*'])? + 1;
            Some(Prototype {
                name: head[at..].to_owned(),
                result: head[..at].trim().to_owned(),
                params: params
                    .split(',')
                    .map(|p| p.trim().to_owned())
                    .filter(|p| p != "void")
                    .collect(),
            })
        })
        .collect()
}

// ---- Writing both sides of each call ---------------------------------------

fn rust_type(goose: &str) -> String {
    match goose.rsplit("::").next().unwrap_or(goose) {
        "bool" => "bool".to_owned(),
        name if name.starts_with(char::is_uppercase) => format!("ffi::{name}"),
        name => name.to_owned(),
    }
}

fn wrap(exports: &[Export], prototypes: &[Prototype]) -> (String, String, String) {
    let (mut c, mut h, mut structs) = (String::new(), String::new(), Vec::new());
    let mut methods = String::from("impl Goose {\n");
    for export in exports {
        let Some(proto) = prototypes.iter().find(|p| p.name == export.c_name) else {
            fail(&format!(
                "could not match `export fn {}` with its C declaration",
                export.name
            ));
        };
        let mut note = |goose: &str| {
            let name = goose.rsplit("::").next().unwrap_or(goose);
            if name.starts_with(char::is_uppercase) && !structs.contains(&name.to_owned()) {
                structs.push(name.to_owned());
            }
        };
        // What C takes and passes on; what Rust takes and passes on.
        let (mut c_in, mut c_out, mut r_in, mut r_out) =
            (vec![], vec![], String::new(), String::new());
        for (i, ((name, goose), c_param)) in export.params.iter().zip(&proto.params).enumerate() {
            let c_type = c_param
                .rsplit_once(' ')
                .map_or(c_param.as_str(), |(t, _)| t);
            let (read_only, plain) = match goose.strip_prefix("const ") {
                Some(rest) => (true, rest),
                None => (false, goose.as_str()),
            };
            let (borrow, pointer) = if read_only {
                ("&", "as_ptr().cast_mut()")
            } else {
                ("&mut ", "as_mut_ptr()")
            };
            let name = format!("r#{name}");
            if let Some(item) = plain.strip_suffix("[:]") {
                if item == "bool" {
                    fail(&format!(
                        "{}: pass `u8[:]` instead of `bool[:]`",
                        export.name
                    ));
                }
                note(item);
                c_in.push(format!("void *a{i}, int64_t n{i}"));
                c_out.push(format!("({c_type}){{ a{i}, n{i} }}"));
                let _ = write!(r_in, ", {name}: {borrow}[{}]", rust_type(item));
                let _ = write!(r_out, "{name}.{pointer}.cast(), {name}.len() as i64, ");
            } else if let Some(item) = plain.strip_suffix('&') {
                note(item);
                c_in.push(format!("void *a{i}"));
                c_out.push(format!("a{i}"));
                let _ = write!(r_in, ", {name}: {borrow}{}", rust_type(item));
                let _ = write!(
                    r_out,
                    "std::ptr::from_{}({name}){}.cast(), ",
                    if read_only { "ref" } else { "mut" },
                    if read_only { ".cast_mut()" } else { "" }
                );
            } else if plain
                .chars()
                .all(|ch| ch.is_alphanumeric() || ch == '_' || ch == ':')
            {
                note(plain);
                c_in.push(format!("{c_type} a{i}"));
                c_out.push(format!("a{i}"));
                let _ = write!(r_in, ", {name}: {}", rust_type(plain));
                let _ = write!(
                    r_out,
                    "{name}{}, ",
                    if plain == "bool" { " as u8" } else { "" }
                );
            } else {
                fail(&format!(
                    "{}: `{goose}` cannot be passed from Rust",
                    export.name
                ));
            }
        }
        let bytes = export.result == "const u8[:]";
        let (arrow, slot, give) = match export.result.as_str() {
            "" => (String::new(), "()".to_owned(), ""),
            "const u8[:]" => (
                " -> Vec<u8>".to_owned(),
                "*const u8".to_owned(),
                "if size == 0 { Vec::new() } else { std::slice::from_raw_parts(result.assume_init(), size as usize).to_vec() }",
            ),
            "bool" => (
                " -> bool".to_owned(),
                "u8".to_owned(),
                "result.assume_init() != 0",
            ),
            other => {
                note(other);
                (
                    format!(" -> {}", rust_type(other)),
                    rust_type(other),
                    "result.assume_init()",
                )
            }
        };
        let store = if export.result.is_empty() {
            ""
        } else {
            "*result = "
        };
        let mut call = c_out.join(", ");
        if bytes {
            call = if call.is_empty() {
                "size".to_owned()
            } else {
                format!("{call}, size")
            };
        }
        c_in.push(format!(
            "{} *result, int64_t *size, int64_t *len",
            proto.result
        ));
        let (c_name, c_in) = (&export.c_name, c_in.join(", "));
        let _ = writeln!(h, "uint8_t *rust_{c_name}({c_in});");
        let _ = writeln!(c, "uint8_t *rust_{c_name}({c_in}) {{\n    gs_contained c;\n    c.msg = NULL;\n    c.len = 0;
    if (gs_setjmp(c.jump)) return rust_failed(&c, len);\n    gs_contain = &c;\n    rust_call = 1;
    {store}{c_name}({call});\n    gs_contain = NULL;\n    rust_call = 0;\n    return NULL;\n}}");
        let _ = writeln!(
            methods,
            "    /// `{}` in `lib.goose`.
    #[track_caller]
    #[allow(clippy::all, clippy::pedantic, unused_mut, unused_variables)]
    pub fn r#{}(&self{r_in}){arrow} {{
        let (mut size, mut len) = (0, 0);
        let mut result = std::mem::MaybeUninit::<{slot}>::uninit();
        // SAFETY: the runtime is running on this thread, every pointer comes
        // from a reference that outlives the call, and `result` is written
        // unless `check` panics.
        unsafe {{
            check(ffi::rust_{c_name}({r_out}result.as_mut_ptr().cast(), &mut size, &mut len), len);
            {give}
        }}
    }}",
            export.name, export.name
        );
    }
    methods.push_str("}\n");
    for name in structs {
        let _ = writeln!(methods, "pub use ffi::{name};");
    }
    let start = "void rust_goose_start(void);\nvoid rust_goose_free(uint8_t *message);\n";
    (c, format!("{start}{h}"), methods)
}

fn bind(header: &Path, out: &Path, target: &str) {
    if cfg!(windows) && env::var_os("LIBCLANG_PATH").is_none() {
        // SAFETY: nothing else in this program is running yet.
        unsafe { env::set_var("LIBCLANG_PATH", LLVM) };
    }
    let bindings = bindgen::Builder::default()
        .header(
            header
                .to_str()
                .unwrap_or_else(|| fail("the build folder's path is not UTF-8")),
        )
        .allowlist_function("goose_exit|rust_.*")
        .allowlist_type(".*_g[0-9]*")
        .rust_edition(bindgen::RustEdition::Edition2024)
        .derive_default(true)
        .clang_arg(format!("--target={target}"))
        .generate()
        .unwrap_or_else(|e| fail(&format!("bindgen: {e}")));
    write(out, &clean_names(&bindings.to_string()));
}

/// Goose writes `ns_Type_gN` in C for `ns::Type` (N is the length of `ns`) and
/// `name_g` for `name`. This gives types and fields their own names back.
fn clean_names(text: &str) -> String {
    let word = |c: char| c.is_ascii_alphanumeric() || c == '_';
    let (mut out, mut rest, mut previous) = (String::new(), text, "");
    while !rest.is_empty() {
        let end = rest.find(|c| !word(c)).unwrap_or(rest.len());
        if end == 0 {
            let next = rest.find(word).unwrap_or(rest.len());
            out.push_str(&rest[..next]);
            rest = &rest[next..];
            continue;
        }
        let token = &rest[..end];
        out.push_str(&if previous == "fn" {
            token.to_owned()
        } else {
            clean(token)
        });
        previous = token;
        rest = &rest[end..];
    }
    out
}

fn clean(token: &str) -> String {
    let Some((name, digits)) = token.rsplit_once("_g") else {
        return token.to_owned();
    };
    if name.is_empty() || name.starts_with("gs_") || !digits.bytes().all(|b| b.is_ascii_digit()) {
        return token.to_owned();
    }
    let name = match digits.parse::<usize>() {
        Ok(n) if name.as_bytes().get(n) == Some(&b'_') => &name[n + 1..],
        Ok(_) => return token.to_owned(),
        Err(_) => name,
    };
    const KEYWORDS: &str = " abstract as async await become box do dyn final gen impl loop macro \
         match mod move mut override priv pub ref static trait try type typeof unsafe unsized use \
         virtual where while yield ";
    if KEYWORDS.contains(&format!(" {name} ")) {
        format!("r#{name}")
    } else {
        name.to_owned()
    }
}

fn compile(c_file: &Path, target: &str, debug: bool) {
    let mut build = cc::Build::new();
    build
        .file(c_file)
        .warnings(false)
        .debug(debug)
        .opt_level(if debug { 0 } else { 2 });
    if target.contains("msvc") {
        // Goose code runs fastest when clang compiles it.
        let clang = on_path("clang-cl").unwrap_or_else(|| Path::new(LLVM).join("clang-cl.exe"));
        if !clang.is_file() {
            fail("LLVM is not installed: winget install LLVM.LLVM");
        }
        build.compiler(clang);
    }
    build.compile("goose_code");
    if target.contains("linux") || target.contains("android") {
        println!("cargo::rustc-link-lib=m");
    }
    if target.contains("linux") && !target.contains("android") {
        println!("cargo::rustc-link-lib=pthread");
    }
}
