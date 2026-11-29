use scripts::*;
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fs::{self};
use std::path::{Path, PathBuf};
use tap::Tap;

#[derive(Clone, Debug, Serialize, Deserialize)]
struct Generation {
    generation: u32,
    current: bool,
    #[serde(rename = "nixosVersion")]
    nixos_version: String,
    #[serde(default)]
    date: String,
}

fn list_generations() -> Result<Vec<Generation>> {
    let raw = Exec::cmd("nixos-rebuild")
        .args(&["list-generations", "--json"])
        .success_output()?
        .stdout_str();
    let mut generations: Vec<Generation> = serde_json::from_str(&raw)?;

    // nixos-rebuild no longer reports the NIXOS_LABEL in nixosVersion, read it from the generation
    for generation in generations.iter_mut() {
        let path = format!(
            "/nix/var/nix/profiles/system-{}-link/nixos-version",
            generation.generation
        );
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

fn select_generations() -> Result<Vec<Generation>> {
    let generations = list_generations()?;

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
    Ok(select_generations()?.into_iter().next().unwrap())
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
        .subcommand(Command::new("delete").about("delete generations"))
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
            Exec::cmd("sudo")
                .args(&[
                    "-E",
                    &format!("/nix/var/nix/profiles/system-{generation}-link/bin/switch-to-configuration"),
                    "test",
                ])
                .success_output()?;
        }
        Some(("use", _)) => {
            let generation = select_generation()?.generation;
            Exec::cmd("sudo")
                .args(&[
                    "-E",
                    &format!("/nix/var/nix/profiles/system-{generation}-link/bin/switch-to-configuration"),
                    "switch",
                ])
                .success_output()?;
        }
        Some(("default", _)) => {
            let generation = select_generation()?.generation;
            Exec::cmd("sudo")
                .args(&[
                    "-E",
                    &format!("/nix/var/nix/profiles/system-{generation}-link/bin/switch-to-configuration"),
                    "boot",
                ])
                .success_output()?;
        }
        Some(("delete", _)) => {
            let generations = select_generations()?;
            let generation_store_paths = generations
                .iter()
                .map(|generation| {
                    fs::read_link(format!(
                        "/nix/var/nix/profiles/system-{}-link",
                        generation.generation
                    ))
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

            let referenced_derivations = generation_store_paths
                .into_iter()
                .flat_map(|generation_store_path| {
                    Exec::cmd("nix-store")
                        .args(&["-qR", &generation_store_path])
                        .success_output()
                        .unwrap()
                        .stdout_str()
                        .trim()
                        .split("\n")
                        .map(|s| s.to_string())
                        .collect::<HashSet<String>>()
                        // also insert the derivation itself
                        .tap_mut(|v| {
                            v.insert(generation_store_path);
                        })
                })
                .collect::<HashSet<String>>();

            Exec::cmd("sudo")
                .args(&["-E", "rm"])
                .args(
                    &generations
                        .into_iter()
                        .map(|generation| {
                            format!(
                                "/nix/var/nix/profiles/system-{}-link",
                                generation.generation
                            )
                        })
                        .collect::<Vec<_>>(),
                )
                .success_output()?;

            let all_dangling_derivations = Exec::cmd("nix-store")
                .args(&["--gc", "--print-dead"])
                .success_output()?
                .stdout_str()
                .lines()
                .filter(|line| line.starts_with("/nix/store"))
                .map(|s| s.to_string())
                .collect::<Vec<_>>();

            let dangling_derivations = referenced_derivations
                .into_iter()
                // ensure it's actually not referenced by anything live anymore
                .filter(|derivation| all_dangling_derivations.contains(derivation))
                .collect::<Vec<_>>();

            if !dangling_derivations.is_empty() {
                for derivation in dangling_derivations {
                    let result = Exec::cmd("nix-store")
                        .args(&["--delete", &derivation])
                        .stdout(subprocess::NullFile)
                        .stderr(subprocess::NullFile)
                        .capture()
                        .ok();

                    if result.is_some() {
                        println!("{}", &derivation);
                    }
                }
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
