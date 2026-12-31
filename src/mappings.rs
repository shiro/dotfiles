use crate::*;

const REPO: &str = "shiro/mappings";

/// Whether SSH works without asking anything and the account may push to the repo.
fn can_push_over_ssh() -> bool {
    // what `git push` runs on the server, which fails without write access
    Exec::cmd("ssh")
        .args(&["-o", "BatchMode=yes", "-o", "ConnectTimeout=5"])
        .args(&["-o", "StrictHostKeyChecking=accept-new"])
        .args(&["git@github.com", &format!("git-receive-pack '{REPO}.git'")])
        .stdin(subprocess::NullFile)
        .stdout(subprocess::Redirection::Pipe)
        .stderr(subprocess::Redirection::Pipe)
        .capture()
        .is_ok_and(|ret| ret.exit_status.success())
}

/// Clones the map2 mappings to ~/project/mappings/main, where the map2 service runs them from.
pub fn main() -> Result<()> {
    let target = format!("{}/project/mappings/main", std::env::var("HOME")?);
    if Path::new(&target).exists() {
        println!("[skip]  ~/project/mappings/main");
        return Ok(());
    }

    let url = if can_push_over_ssh() {
        format!("git@github.com:{REPO}.git")
    } else {
        format!("https://github.com/{REPO}.git")
    };
    Exec::cmd("git")
        .args(&["clone", "--quiet", &url, &target])
        .env("GIT_TERMINAL_PROMPT", "0")
        .success_output()?;
    println!("[clone] ~/project/mappings/main ({url})");

    Ok(())
}
