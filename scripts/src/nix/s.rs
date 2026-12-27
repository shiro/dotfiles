use rayon::prelude::*;
use scripts::*;
use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use std::fs::{self};
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, Serialize, Deserialize)]
struct Generation {
    generation: u32,
    current: bool,
    #[serde(rename = "nixosVersion")]
    nixos_version: String,
    #[serde(default)]
    date: String,
}

const SYSTEM_PROFILE: &str = "/nix/var/nix/profiles/system";

fn generation_link(generation: u32) -> String {
    format!("{SYSTEM_PROFILE}-{generation}-link")
}

/// Makes `generation` the current one. Without this it's not protected from deletion, and the next
/// boot menu update would make another generation the default again.
fn set_system_profile(generation: u32) -> Result<()> {
    Exec::cmd("sudo")
        .args(&["nix-env", "--profile", SYSTEM_PROFILE])
        .args(&["--switch-generation", &generation.to_string()])
        .success_output()
        .map_err(|e| anyhow!("failed to make generation {generation} the current one: {e}"))?;
    Ok(())
}

/// Runs `switch-to-configuration` of the system at `system`.
fn switch_to_configuration(system: &str, action: &str) -> Result<()> {
    Exec::cmd("sudo")
        .args(&[
            "-E",
            &format!("{system}/bin/switch-to-configuration"),
            action,
        ])
        .success_output()
        .map_err(|e| anyhow!("'switch-to-configuration {action}' of '{system}' failed: {e}"))?;
    Ok(())
}

fn list_generations() -> Result<Vec<Generation>> {
    let raw = Exec::cmd("nixos-rebuild")
        .args(&["list-generations", "--json"])
        .success_output()?
        .stdout_str();
    let mut generations: Vec<Generation> = serde_json::from_str(&raw)?;

    // nixos-rebuild no longer reports the NIXOS_LABEL in nixosVersion, read it from the generation
    for generation in generations.iter_mut() {
        let path = format!("{}/nixos-version", generation_link(generation.generation));
        if let Ok(label) = fs::read_to_string(path) {
            generation.nixos_version = label.trim().to_string();
        }
    }

    Ok(generations)
}

fn format_column(header_columns: &[&str], data_rows: Vec<Vec<String>>) -> (String, Vec<String>) {
    let mut header = "".to_string();
    let mut rows = vec!["".to_string(); data_rows.len()];

    for col_idx in 0..header_columns.len() {
        if col_idx != 0 {
            header.push_str(" ");
            rows.iter_mut().for_each(|v| v.push_str(" "));
        }

        let w = data_rows
            .iter()
            .map(|v| v[col_idx].len())
            .reduce(|l, r| l.max(r))
            .unwrap_or_default()
            .max(header_columns[col_idx].len());
        header.push_str(&format!("{: <w$}", header_columns[col_idx]));
        rows.iter_mut()
            .enumerate()
            .for_each(|(row_idx, v)| v.push_str(&format!("{: <w$}", data_rows[row_idx][col_idx])));
    }

    (header, rows)
}

/// Generations that can be deleted without breaking the system: excludes the one the system
/// profile points to, the running one and the booted one.
fn list_deletable_generations() -> Result<Vec<Generation>> {
    let resolve =
        |path: &str| fs::canonicalize(path).map_err(|e| anyhow!("failed to resolve '{path}': {e}"));
    let in_use = [SYSTEM_PROFILE, "/run/current-system", "/run/booted-system"]
        .into_iter()
        .map(resolve)
        .collect::<Result<Vec<_>>>()?;

    let mut deletable = vec![];
    for generation in list_generations()? {
        let system = resolve(&generation_link(generation.generation))?;
        if !generation.current && !in_use.contains(&system) {
            deletable.push(generation);
        }
    }

    if deletable.is_empty() {
        Err(anyhow!("no generations to delete, all of them are in use"))?;
    }
    Ok(deletable)
}

fn select_generations(generations: &[Generation]) -> Result<Vec<Generation>> {
    let (header, rows) = format_column(
        &["", "generation", "name"],
        generations
            .iter()
            .enumerate()
            .map(|(idx, v)| {
                vec![
                    idx.to_string(),
                    v.generation.to_string(),
                    v.nixos_version.to_string(),
                ]
            })
            .collect(),
    );

    let ret = Exec::cmd("fzf")
        .args(&["-m"])
        .args(&["--header", &header.trim_start()])
        .args(&["--bind", "enter:accept-non-empty"])
        .args(&["--with-nth", "2.."])
        .args(&[
            "--bind",
            "ctrl-a:select-all,ctrl-d:deselect-all,ctrl-t:toggle-all",
        ])
        .stdin(rows.join("\n").as_ref())
        .success_output()?
        .stdout_str();

    let selected = ret
        .split("\n")
        .filter(|line| !line.is_empty())
        .map(|line| line.split_once(" ").unwrap().0.parse::<u32>().unwrap())
        .map(|idx| &generations[idx as usize])
        .cloned()
        .collect::<Vec<_>>();

    if selected.is_empty() {
        Err(anyhow!("no generation selected"))?;
    }

    Ok(selected)
}

fn select_generation() -> Result<Generation> {
    Ok(select_generations(&list_generations()?)?
        .into_iter()
        .next()
        .unwrap())
}

/// Runs a command interactively (output goes to the terminal) inside `dir`.
/// `PWD` is set explicitly since the NixOS configs resolve paths via `builtins.getEnv "PWD"`.
fn run_interactive_in(dir: &Path, cmd: &str, args: &[&str]) -> Result<()> {
    let ret = Exec::cmd(cmd)
        .args(args)
        .cwd(dir)
        .env("PWD", dir)
        .stdout(subprocess::Redirection::Merge)
        .capture()?;
    if !ret.exit_status.success() {
        Err(anyhow!(
            "process '{cmd} {}' exited a non-zero exit status",
            args.join(" ")
        ))?;
    }
    Ok(())
}

/// Resolves the system flake directory from `$NIXOS_SYSTEM_FLAKE`.
fn system_flake_dir() -> Result<PathBuf> {
    let dir = std::env::var("NIXOS_SYSTEM_FLAKE")
        .ok()
        .filter(|v| !v.is_empty())
        .ok_or_else(|| anyhow!("$NIXOS_SYSTEM_FLAKE is not set"))?;
    let dir = Path::new(&dir)
        .canonicalize()
        .map_err(|e| anyhow!("invalid $NIXOS_SYSTEM_FLAKE '{dir}': {e}"))?;
    if !dir.join("flake.nix").is_file() {
        Err(anyhow!(
            "no 'flake.nix' found in $NIXOS_SYSTEM_FLAKE '{}'",
            dir.display()
        ))?;
    }
    Ok(dir)
}

/// Builds and switches to a new generation from the flake in `dir`.
fn new_generation(dir: &Path, message: Option<&String>) -> Result<()> {
    let tmp = "/tmp/nixos-label";
    let msg = if let Some(msg) = message {
        msg.clone()
    } else {
        run_cmd_interactive(&format!("vim {tmp}"))?;
        let content = fs::read_to_string(tmp)?.trim().to_string();
        if content.is_empty() {
            Err(anyhow!("message is required"))?
        }
        content
    };

    let now = Utc::now().format("%Y.%m.%d-%H:%M");
    // system.nixos.label only allows [a-zA-Z0-9:_.-]; map everything else to '_'.
    let label: String = format!("{now} {msg}")
        .chars()
        .map(|c| {
            if c.is_ascii_alphanumeric() || matches!(c, ':' | '_' | '.' | '-') {
                c
            } else {
                '_'
            }
        })
        .collect();
    std::env::set_var("NIXOS_LABEL", label);

    run_interactive_in(
        dir,
        "sudo",
        &[
            "-EH",
            "nixos-rebuild",
            "switch",
            "--flake",
            "path:.#default",
            "--impure",
        ],
    )?;

    let _ = fs::remove_file(tmp);
    Ok(())
}

/// What each valid store path depends on.
#[derive(Default)]
struct StoreGraph {
    /// path -> store paths it refers to
    references: HashMap<String, Vec<String>>,
    /// path -> the .drv that built it
    deriver: HashMap<String, String>,
    /// .drv -> store paths it builds
    outputs: HashMap<String, Vec<String>>,
}

impl StoreGraph {
    fn load() -> Result<Self> {
        let dump = Exec::cmd("nix-store")
            .arg("--dump-db")
            .success_output()?
            .stdout_str();
        let mut graph = Self::parse_dump(&dump)?;

        graph.outputs = graph
            .references
            .par_iter()
            .filter(|(path, _)| path.ends_with(".drv"))
            .map(|(path, _)| {
                let drv = fs::read(path).map_err(|e| anyhow!("failed to read '{path}': {e}"))?;
                let outputs = parse_drv_outputs(&String::from_utf8_lossy(&drv))
                    .ok_or_else(|| anyhow!("failed to parse '{path}'"))?;
                Ok((path.clone(), outputs))
            })
            .collect::<Result<_>>()?;

        Ok(graph)
    }

    /// Parses `nix-store --dump-db`, for each path:
    /// path, hash, size, deriver (may be empty), number of references, references (one per line)
    fn parse_dump(dump: &str) -> Result<Self> {
        let mut graph = Self::default();
        let mut lines = dump.lines();
        while let Some(path) = lines.next() {
            let mut field = || {
                lines
                    .next()
                    .ok_or_else(|| anyhow!("unexpected end of the nix database dump at '{path}'"))
            };
            let (_hash, _size, deriver) = (field()?, field()?, field()?);
            let count = field()?.parse::<usize>()?;
            let references = (0..count)
                .map(|_| field().map(str::to_string))
                .collect::<Result<Vec<_>>>()?;

            if !deriver.is_empty() {
                graph.deriver.insert(path.to_string(), deriver.to_string());
            }
            graph.references.insert(path.to_string(), references);
        }
        Ok(graph)
    }

    /// Everything reachable from `start` via references and derivation outputs (including `start`),
    /// and optionally also via derivers. Paths that aren't in the store are skipped.
    fn closure<'a>(
        &'a self,
        start: impl IntoIterator<Item = &'a String>,
        follow_derivers: bool,
    ) -> HashSet<&'a String> {
        let mut seen = HashSet::new();
        let mut queue = start.into_iter().collect::<Vec<_>>();
        while let Some(path) = queue.pop() {
            let Some(references) = self.references.get(path) else {
                continue;
            };
            if !seen.insert(path) {
                continue;
            }
            queue.extend(references);
            queue.extend(self.outputs.get(path).into_iter().flatten());
            if follow_derivers {
                queue.extend(self.deriver.get(path));
            }
        }
        seen
    }

    /// Paths introduced by building `systems` that are dead and that nothing else in the store
    /// depends on at any depth.
    ///
    /// "Nothing else" includes dead paths (one-off shells, unpinned builds, ...). An unrelated .drv
    /// also keeps the outputs of its dependencies, since a `nix-shell` environment only exists in
    /// the store as a .drv.
    fn garbage(&self, systems: &[String], dead: &HashSet<String>) -> Vec<String> {
        let system_derivers = systems.iter().filter_map(|path| self.deriver.get(path));
        let candidates = self
            .closure(systems.iter().chain(system_derivers), false)
            .into_iter()
            .filter(|path| dead.contains(*path))
            .collect::<HashSet<_>>();

        let others = self
            .references
            .keys()
            .filter(|path| !candidates.contains(path));
        // nix refuses to delete a .drv before its outputs (keep-derivations), so keep derivers too
        let needed = self.closure(others, true);

        let mut garbage = candidates
            .difference(&needed)
            .map(|path| path.to_string())
            .collect::<Vec<_>>();
        garbage.sort();
        garbage
    }
}

/// Extracts the output paths of a .drv: `Derive([("out","/nix/store/...","",""),...],[...`
fn parse_drv_outputs(drv: &str) -> Option<Vec<String>> {
    let outputs = &drv[drv.find("[(")? + 2..];
    let outputs = &outputs[..outputs.find(")]")?];
    outputs
        .split("),(")
        .map(|output| Some(output.split('"').nth(3)?.to_string()))
        // the path is empty if it's not known before building
        .filter(|path| path.as_ref().map_or(true, |path| !path.is_empty()))
        .collect()
}

/// Finds store paths which only the (already removed) `systems` need.
fn find_garbage(systems: &[String]) -> Result<Vec<String>> {
    // must run before loading the graph: paths added in between then count as not dead
    let dead = Exec::cmd("nix-store")
        .args(&["--gc", "--print-dead"])
        .stdout(subprocess::Redirection::Pipe)
        .stderr(subprocess::NullFile)
        .success_output()?
        .stdout_str()
        .lines()
        .filter(|line| line.starts_with("/nix/store/"))
        .map(str::to_string)
        .collect::<HashSet<_>>();

    Ok(StoreGraph::load()?.garbage(systems, &dead))
}

/// Deletes `paths` in a single nix call, so that nix works out the order. They are passed via stdin
/// since there can be too many for the command line. Nix itself refuses to delete anything that is
/// alive or has referrers outside of `paths`.
fn delete_store_paths(paths: &[String]) -> Result<()> {
    Exec::cmd("nix")
        .args(&["--extra-experimental-features", "nix-command"])
        .args(&["store", "delete", "--stdin"])
        .stdin(paths.join("\n").as_str())
        .success_output()
        .map_err(|e| anyhow!("failed to delete some store paths: {e}"))?;
    Ok(())
}

fn main() -> Result<()> {
    use clap::Command;
    let cmd = clap::command!()
        .subcommand_required(true)
        .after_help("shell wrapper only (not handled by this binary):\n  skip    skip the auto nix shell for this shell session")
        .subcommand(Command::new("list").about("lists all generations"))
        .subcommand(
            Command::new("new").about("builds a new generation").arg(
                clap::arg!(-m --message <MESSAGE> "Sets the message for the new generation")
                    .required(false),
            ),
            // .arg(arg!(-l --list "lists test values").action(ArgAction::SetTrue)),
        )
        .subcommand(
            Command::new("new-system")
                .about("builds a new generation from the system flake ($NIXOS_SYSTEM_FLAKE)")
                .arg(
                    clap::arg!(-m --message <MESSAGE> "Sets the message for the new generation")
                        .required(false),
                ),
        )
        .subcommand(Command::new("test").about("select a generation and use it"))
        .subcommand(
            Command::new("use")
                .about("select a generation, use it, and set it as the boot default"),
        )
        .subcommand(
            Command::new("default").about("select a generation and set it as the boot default"),
        )
        .subcommand(
            Command::new("run")
                .about("spinns up a temporary shell with requested applications provided")
                .arg(clap::arg!(...<application> "applications to provide")),
        )
        .subcommand(Command::new("dev").about("run a dev shell"))
        .subcommand(
            Command::new("pin").about(
                "pins the dependencies of a shell.nix file, preventing them from being GCed",
            ),
        )
        .subcommand(
            Command::new("pins")
                .about("lists all pinned shell.nix files, whose dependencies will not get GCed"),
        )
        .subcommand(Command::new("delete").about("delete generations that are not in use, and everything only they need"))
        .subcommand(
            Command::new("gc")
                .about("garbage collect")
                .arg(clap::arg!(-l --list "list dead derivations instead of deleting them")),
        )
        .subcommand(Command::new("update").about("update the flake to the latest version"))
        .subcommand(
            Command::new("update-system")
                .about("update the system flake ($NIXOS_SYSTEM_FLAKE) to the latest version"),
        )
        .subcommand(
            Command::new("lookup")
                .about("lookup a file in PATH, follow symlinks and find nix store folder if applicable")
                .arg(clap::arg!(<file> "file to lookup")),
        );
    let matches = &cmd.get_matches();

    match matches.subcommand() {
        Some(("list", _)) => {
            let generations = list_generations()?;

            let (header, rows) = format_column(
                &["generation", "current", "created at", "name"],
                generations
                    .iter()
                    .map(|v| {
                        let current = if v.current { "yes" } else { " " };
                        let (date, name) = match v.nixos_version.split_once("_") {
                            Some((date, name)) => (date.replacen("-", " ", 1), name),
                            None => (v.date.clone(), v.nixos_version.as_str()),
                        };
                        vec![
                            v.generation.to_string(),
                            current.to_string(),
                            date,
                            name.to_string(),
                        ]
                    })
                    .collect(),
            );

            println!("{}\n{}", header, rows.join("\n"));
        }
        Some(("new", matches)) => {
            new_generation(
                &std::env::current_dir()?,
                matches.get_one::<String>("message"),
            )?;
        }
        Some(("new-system", matches)) => {
            new_generation(&system_flake_dir()?, matches.get_one::<String>("message"))?;
        }
        Some(("test", _)) => {
            let generation = select_generation()?.generation;
            switch_to_configuration(&generation_link(generation), "test")?;
        }
        Some(("use", _)) => {
            let generation = select_generation()?.generation;
            set_system_profile(generation)?;
            switch_to_configuration(&generation_link(generation), "switch")?;
        }
        Some(("default", _)) => {
            let generation = select_generation()?.generation;
            set_system_profile(generation)?;
            switch_to_configuration(&generation_link(generation), "boot")?;
        }
        Some(("delete", _)) => {
            let generations = select_generations(&list_deletable_generations()?)?;
            let generation_store_paths = generations
                .iter()
                .map(|generation| {
                    fs::read_link(generation_link(generation.generation))
                        .map(|path| path.to_string_lossy().into_owned())
                        .map_err(|e| {
                            anyhow!(
                                "Failed to read link for generation {}: {}",
                                generation.generation,
                                e
                            )
                        })
                })
                .collect::<Result<Vec<String>>>()?;

            Exec::cmd("sudo")
                .args(&["-E", "rm"])
                .args(
                    &generations
                        .into_iter()
                        .map(|generation| generation_link(generation.generation))
                        .collect::<Vec<_>>(),
                )
                .success_output()?;

            // drops the deleted generations from the boot menu; must succeed before their files are
            // deleted, otherwise the menu would have entries that can't boot
            println!("updating the boot menu...");
            switch_to_configuration(SYSTEM_PROFILE, "boot")?;

            println!("looking for store paths only the deleted generations need...");
            let garbage = find_garbage(&generation_store_paths)?;
            if garbage.is_empty() {
                println!("nothing to garbage collect");
            } else {
                delete_store_paths(&garbage)?;
            }
        }
        Some(("pin", _)) => {
            if Path::new("shell.nix").exists() {
                Exec::cmd("nix-build")
                    .args(&[
                        "shell.nix",
                        "-A",
                        "inputDerivation",
                        "-o",
                        ".nix-shell-inputs",
                    ])
                    .success_output()?;
                return Ok(());
            }
            if Path::new("flake.nix").exists() {
                Exec::cmd("nix")
                    .args(&[
                        "build",
                        "path:.#devShells.x86_64-linux.default.inputDerivation",
                        "-o",
                        ".nix-shell-inputs",
                    ])
                    .success_output()?;
                return Ok(());
            }
            Err(anyhow!(
                "couldn't find 'shell.nix' or 'flake.nix' in current directory"
            ))?;
        }
        Some(("pins", _)) => {
            let mut paths = fs::read_dir("/nix/var/nix/gcroots/auto")
                .unwrap()
                .into_iter()
                .map(|path| path.unwrap().path())
                .filter(|path| path.is_symlink())
                .map(|path| fs::read_link(path).unwrap())
                .filter(|path| path.ends_with(".nix-shell-inputs"))
                .map(|path| path.parent().unwrap().to_path_buf())
                .collect::<Vec<_>>();

            paths.sort();

            for path in paths {
                println!("{}", path.display());
            }
        }
        Some(("run", m)) => {
            let applications = m
                .get_many::<String>("application")
                .unwrap()
                .cloned()
                .collect::<Vec<_>>();

            run_cmd_interactive(&format!(
                "nix-shell --command zsh -p {}",
                applications.join(" ")
            ))?;
        }
        Some(("dev", _)) => {
            if std::env::var("TMP")
                .unwrap_or_default()
                .starts_with("/tmp/nix-shell-")
            {
                Err(anyhow!("Already in a dev shell, nesting is forbidden"))?;
            }

            // search upwards from the current directory for a shell.nix (or default.nix)
            let cwd = std::env::current_dir()?;
            let shell_file = cwd
                .ancestors()
                .flat_map(|dir| [dir.join("shell.nix"), dir.join("default.nix")])
                .find(|path| path.is_file())
                .ok_or_else(|| {
                    anyhow!("couldn't find 'shell.nix' or 'default.nix' in current or parent directories")
                })?;

            let _ = Exec::cmd("nix-shell")
                .arg(&shell_file)
                .args(&["--command", "zsh"])
                .join();
        }
        Some(("gc", args)) => {
            let list = args.get_one("list").cloned().unwrap_or(false);

            if list {
                let raw = Exec::cmd("nix-store")
                    .args(&["--gc", "--print-dead"])
                    .stdout(subprocess::Redirection::Pipe)
                    .stderr(subprocess::NullFile)
                    .success_output()?
                    .stdout_str();

                raw.trim_end()
                    .split("\n")
                    .filter(|line| line.contains("-"))
                    .map(|line| line.split_once("-").unwrap().1)
                    .for_each(|name| println!("{name}"));

                return Ok(());
            }

            Exec::cmd("sudo")
                .args(&["-E", "nix-collect-garbage"])
                .success_output()?;
        }
        Some(("update", _)) => {
            run_cmd_interactive(&format!("nix flake update"))?;
        }
        Some(("update-system", _)) => {
            run_interactive_in(&system_flake_dir()?, "nix", &["flake", "update"])?;
        }
        Some(("lookup", matches)) => {
            let file = matches.get_one::<String>("file").unwrap();

            let location = Exec::cmd("which")
                .arg(file)
                .success_output()
                .map_err(|_| anyhow!("'{}' not found in PATH", file))?
                .stdout_str()
                .trim()
                .to_string();

            // Follow symlinks to get the final location
            let final_location = Path::new(&location)
                .canonicalize()
                .map_err(|e| anyhow!("Failed to resolve symlinks: {}", e))?
                .to_string_lossy()
                .to_string();

            // Check if the final location is in /nix/store
            if final_location.starts_with("/nix/store/") {
                // Extract the full store path: /nix/store/<hash-name>/... -> /nix/store/<hash-name>
                if let Some(store_path) = final_location.strip_prefix("/nix/store/") {
                    if let Some(folder_name) = store_path.split('/').next() {
                        println!("/nix/store/{}", folder_name);
                    }
                }
            }
        }
        _ => unreachable!(),
    };

    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// (path, references, deriver, outputs)
    type Entry<'a> = (&'a str, &'a [&'a str], &'a str, &'a [&'a str]);

    fn garbage(entries: &[Entry], alive: &[&str]) -> Vec<String> {
        let strings = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        let mut graph = StoreGraph::default();
        for (path, references, deriver, outputs) in entries {
            graph
                .references
                .insert(path.to_string(), strings(references));
            if !deriver.is_empty() {
                graph.deriver.insert(path.to_string(), deriver.to_string());
            }
            graph.outputs.insert(path.to_string(), strings(outputs));
        }
        let dead = entries
            .iter()
            .map(|entry| entry.0.to_string())
            .filter(|path| !alive.contains(&path.as_str()))
            .collect();
        graph.garbage(&["sys".to_string()], &dead)
    }

    const SYSTEM: [Entry; 6] = [
        ("sys", &["sys", "app"], "sys.drv", &[]),
        ("app", &["lib"], "app.drv", &[]),
        ("lib", &[], "", &[]),
        ("sys.drv", &["app.drv"], "", &["sys"]),
        ("app.drv", &["gcc.drv"], "", &["app"]),
        ("gcc.drv", &[], "", &["gcc", "gcc-man-not-in-store"]),
    ];

    fn with(extra: &[Entry<'static>]) -> Vec<Entry<'static>> {
        SYSTEM.iter().chain(extra).cloned().collect()
    }

    #[test]
    fn collects_runtime_and_build_dependencies() {
        let entries = with(&[("gcc", &[], "gcc.drv", &[]), ("unrelated", &[], "", &[])]);
        assert_eq!(
            garbage(&entries, &[]),
            ["app", "app.drv", "gcc", "gcc.drv", "lib", "sys", "sys.drv"]
        );
    }

    #[test]
    fn keeps_dependencies_of_dead_one_offs() {
        let entries = with(&[
            ("one-off", &["wrapper"], "", &[]),
            ("wrapper", &["lib"], "", &[]),
        ]);
        assert_eq!(
            garbage(&entries, &[]),
            ["app", "app.drv", "gcc.drv", "sys", "sys.drv"]
        );
    }

    #[test]
    fn keeps_outputs_used_by_nix_shell_derivations() {
        let entries = with(&[("shell.drv", &["app.drv"], "", &["shell-never-built"])]);
        assert_eq!(garbage(&entries, &[]), ["sys", "sys.drv"]);
    }

    #[test]
    fn keeps_dependencies_of_live_paths() {
        assert_eq!(garbage(&with(&[]), &["app"]), ["sys", "sys.drv"]);
        assert!(garbage(&with(&[]), &["sys"]).is_empty());
    }

    #[test]
    fn parses_drv_outputs() {
        let drv = r#"Derive([("dev","/nix/store/a-dev","",""),("out","/nix/store/a","r:sha256","ff")],[("/nix/store/b.drv",["out"])],[],"x","y",[],[("k","[(v)]")])"#;
        assert_eq!(
            parse_drv_outputs(drv).unwrap(),
            ["/nix/store/a-dev", "/nix/store/a"]
        );
        let floating = r#"Derive([("out","","r:sha256","")],[],[],"x","y",[],[])"#;
        assert!(parse_drv_outputs(floating).unwrap().is_empty());
        assert!(parse_drv_outputs("garbage").is_none());
    }

    #[test]
    fn parses_database_dump() {
        let graph =
            StoreGraph::parse_dump("a\nhash\n1\n\n0\nb\nhash\n2\nb.drv\n2\na\nb\n").unwrap();
        assert!(graph.references["a"].is_empty());
        assert_eq!(graph.references["b"], ["a", "b"]);
        assert_eq!(graph.deriver.get("a"), None);
        assert_eq!(graph.deriver["b"], "b.drv");
        assert!(StoreGraph::parse_dump("a\nhash\n1\n\n2\nb\n").is_err());
    }
}
