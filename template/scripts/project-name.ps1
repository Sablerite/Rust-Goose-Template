# The rules for project names, shared by everything that sets one: the
# command that creates a project and `just rename-app`. Load it with
#   . (Join-Path <scripts folder> 'project-name.ps1')
# Works in PowerShell 7 and Windows PowerShell 5.1.

# Names that would break Rust, Goose, C or Windows somewhere in the project.
$script:ReservedProjectNames = @(
    # Rust keywords, strict and reserved
    'as', 'async', 'await', 'break', 'const', 'continue', 'crate', 'dyn', 'else', 'enum', 'extern',
    'false', 'fn', 'for', 'if', 'impl', 'in', 'let', 'loop', 'match', 'mod', 'move', 'mut', 'pub',
    'ref', 'return', 'self', 'static', 'struct', 'super', 'trait', 'true', 'type', 'unsafe', 'use',
    'where', 'while', 'abstract', 'become', 'box', 'do', 'final', 'gen', 'macro', 'override', 'priv',
    'try', 'typeof', 'unsized', 'virtual', 'yield',
    # Rust's own crates and the ones every project uses
    'core', 'std', 'alloc', 'test', 'proc_macro',
    'bindgen', 'cc', 'divan', 'proptest', 'windows_sys',
    # Goose keywords and the project's fixed names
    'import', 'namespace', 'export', 'simd', 'recursive', 'var', 'pad', 'reusable', 'guard', 'defer',
    'block', 'null', 'bool', 'varint', 'thread_fn', 'goose', 'kernels', 'bridge', 'main',
    'i8', 'i16', 'i32', 'i64', 'u8', 'u16', 'u32', 'u64', 'f32', 'f64',
    # Goose standard library modules
    'dictionary', 'vec', 'math', 'os', 'binary', 'base64', 'csv', 'json', 'regex', 'audio', 'gfx',
    'physics', 'ui', 'ffi', 'rng',
    # C keywords
    'auto', 'case', 'char', 'default', 'double', 'float', 'goto', 'int', 'long', 'register',
    'short', 'signed', 'sizeof', 'switch', 'typedef', 'union', 'unsigned', 'void', 'volatile',
    'inline', 'restrict',
    # Windows device names, which cannot be folder names
    'con', 'prn', 'aux', 'nul', 'com1', 'com2', 'com3', 'com4', 'com5', 'com6', 'com7', 'com8',
    'com9', 'lpt1', 'lpt2', 'lpt3', 'lpt4', 'lpt5', 'lpt6', 'lpt7', 'lpt8', 'lpt9',
    # Fixed folder and file names in every project: renaming away from one of
    # these would rename that folder or file everywhere too
    'src', 'lib', 'build', 'bin', 'tests', 'benches', 'examples', 'assets', 'config', 'data',
    'docs', 'design', 'scripts', 'platform', 'crates', 'target', 'cargo', 'justfile', 'readme',
    'manual', 'conventions', 'doctor', 'reference', 'memory', 'testing', 'safety', 'properties'
)

# Files whose contents hold the project name. Everything else is copied or
# left as it is.
$script:ProjectTextExtensions = @('.rs', '.toml', '.md', '.goose', '.build', '.json', '.ps1', '.txt',
    '.yml', '.yaml', '.lock', '.gitignore', '.gitattributes', '.editorconfig', '.goose-version')
$script:ProjectTextNames = @('justfile')

function Test-ProjectTextFile([System.IO.FileInfo]$File) {
    return ($script:ProjectTextExtensions -contains $File.Extension.ToLower()) -or
        ($script:ProjectTextNames -contains $File.Name)
}

# Returns $null for a good name, or a message saying what is wrong with it.
function Test-ProjectName([string]$Name) {
    if ($Name -cnotmatch '^[a-z][a-z0-9]*(-[a-z0-9]+)*$') {
        return ("'{0}' is not a valid project name. Use lowercase letters, digits and single hyphens, starting with a letter (for example: my-app)." -f $Name)
    }
    if ($Name.Length -gt 48) {
        return 'the project name is longer than 48 characters.'
    }
    $snake = ConvertTo-SnakeName $Name
    if ($script:ReservedProjectNames -contains $snake -or $snake.StartsWith('gs_')) {
        return ("'{0}' is a name Rust, Goose, C or Windows reserves. Pick another name." -f $Name)
    }
    return $null
}

# "goose v2026.8 (runtime ...)" -> 2026.8, to compare releases.
function ConvertTo-GooseVersion([string]$Text) {
    if ($Text -match 'v(\d+\.\d+(\.\d+)?)') { return [version]$Matches[1] }
    return [version]'0.0'
}

# my-app -> my_app (crate names in code, Goose export prefixes)
function ConvertTo-SnakeName([string]$Name) {
    return $Name.Replace('-', '_')
}

# my-app -> My App (titles in the docs)
function ConvertTo-TitleName([string]$Name) {
    return ($Name.Split('-') | ForEach-Object { $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1) }) -join ' '
}

# Replaces the old project name with the new one in $Text, in all three
# forms (my-app, my_app, My App), in one pass so nothing is renamed twice.
#
# Only whole names count: a form preceded or followed by a letter or digit
# (or preceded by `_`, or by `-` for the hyphenated form) is part of a longer
# word and is left alone. Renaming `game` changes `game-core` and
# `game_saxpy` but not `gamepad`, `endgame` or `GameState`.
#
# A one-word name is the same word in its hyphenated and snake forms, so the
# place decides: followed by `_` or `::` it is code (`game_core::run`) and
# gets the new snake form; anywhere else it gets the hyphenated form.
function Rename-ProjectText([string]$Text, [string]$OldName, [string]$NewName) {
    $oldSnake = ConvertTo-SnakeName $OldName
    $newSnake = ConvertTo-SnakeName $NewName
    $newTitle = ConvertTo-TitleName $NewName
    $oneWord = -not $OldName.Contains('-')
    # (Each element in parentheses: in PowerShell `,` binds tighter than `+`.)
    $parts = @(
        ('(?<title>(?<![A-Za-z0-9])' + [regex]::Escape((ConvertTo-TitleName $OldName)) + '(?![A-Za-z0-9]))'),
        ('(?<kebab>(?<![A-Za-z0-9_-])' + [regex]::Escape($OldName) + '(?![A-Za-z0-9]))')
    )
    if (-not $oneWord) {
        $parts += ('(?<snake>(?<![A-Za-z0-9_])' + [regex]::Escape($oldSnake) + '(?![A-Za-z0-9]))')
    }
    $regex = [regex]($parts -join '|')
    $source = $Text
    $evaluator = {
        param($m)
        if ($m.Groups['title'].Success) { return $newTitle }
        if ($m.Groups['snake'].Success) { return $newSnake }
        if ($oneWord) {
            $after = $m.Index + $m.Length
            if ($after -lt $source.Length -and ($source[$after] -eq '_' -or
                    ($after + 1 -lt $source.Length -and $source.Substring($after, 2) -eq '::'))) {
                return $newSnake
            }
        }
        return $NewName
    }.GetNewClosure()
    return $regex.Replace($Text, [System.Text.RegularExpressions.MatchEvaluator]$evaluator)
}
