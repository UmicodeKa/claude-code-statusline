#!/usr/bin/env node
// Configure git to use .githooks/ as the hooks directory.
// Must never fail the install (CI / no-git / non-repo environments).
//
// The value must stay relative: git resolves it against the worktree root, so it
// survives directory renames. If it is an absolute path and the directory is
// renamed, git silently runs no hooks at all.

import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { access, constants, realpath } from 'node:fs/promises';
import { resolve } from 'node:path';

const execFileAsync = promisify(execFile);

const HOOKS_PATH = '.githooks';
const MANUAL_FIX = `git config --local --replace-all core.hooksPath ${HOOKS_PATH}`;

const repoRoot = resolve(import.meta.dirname, '..');

async function git(...args) {
  const { stdout } = await execFileAsync('git', args, { cwd: repoRoot });
  return stdout;
}

// Returns '' when unset. Any other failure is thrown, so that an unreadable
// value is never mistaken for an unset one and overwritten.
async function readHooksPath(...scope) {
  try {
    const stdout = await git('config', ...scope, '--type=path', '--get', 'core.hooksPath');
    return stdout.replace(/\r?\n$/, '');
  } catch (error) {
    if (error.code === 1) return '';
    throw error;
  }
}

// Returns null only when the path does not exist. Other errors (e.g. EACCES)
// are thrown: they don't prove that the target is gone.
async function realpathOrNull(path) {
  try {
    return await realpath(path);
  } catch (error) {
    if (error.code === 'ENOENT' || error.code === 'ENOTDIR') return null;
    throw error;
  }
}

// True when the value is dangling, or is just another spelling of this
// repository's own .githooks (in any worktree).
//
// Local config is shared by all worktrees and git resolves a relative value
// against each of them, so a value that is dangling here may still be a working
// custom setup elsewhere (e.g. an untracked dir in the main checkout).
async function isRepairable(value) {
  const worktrees = (await git('worktree', 'list', '--porcelain'))
    .split(/\r?\n/)
    .filter((line) => line.startsWith('worktree '))
    .map((line) => line.slice('worktree '.length));

  // In a submodule or with --separate-git-dir, git lists the git directory instead of
  // the checkout, so add the checkout itself.
  worktrees.push(repoRoot);

  const ownHooksDirs = new Set();
  const targets = new Set();
  for (const worktree of worktrees) {
    // A worktree we cannot inspect is simply not a match.
    ownHooksDirs.add(await realpathOrNull(resolve(worktree, HOOKS_PATH)).catch(() => null));
    targets.add(await realpathOrNull(resolve(worktree, value)));
  }
  return [...targets].every((target) => target === null || ownHooksDirs.has(target));
}

async function main() {
  // No .git (installed as dependency / tarball) -> nothing to configure.
  try {
    await access(resolve(repoRoot, '.git'), constants.F_OK);
  } catch {
    return;
  }

  const existing = await readHooksPath();
  if (existing === HOOKS_PATH) return;

  // Respect a contributor's own hooks setup (Husky, a custom dir, etc.).
  // Only a local value may be repaired: a global one is shared with other repos.
  if (existing) {
    const isLocal = (await readHooksPath('--local')) === existing;
    if (!isLocal || !(await isRepairable(existing))) {
      console.warn(
        `setup-hooks: core.hooksPath is already set to '${existing}'; ` +
          `leaving it unchanged. To enable this repository's git hooks, run: ${MANUAL_FIX}`,
      );
      return;
    }
  }

  // --replace-all: a plain write fails when the key has multiple values.
  await git('config', '--local', '--replace-all', 'core.hooksPath', HOOKS_PATH);

  // A higher-priority scope (e.g. config.worktree) can still win over the local value.
  const effective = await readHooksPath();
  if (effective !== HOOKS_PATH) {
    console.warn(
      `setup-hooks: core.hooksPath is still '${effective}' after setting it to '${HOOKS_PATH}'; ` +
        "this repository's git hooks are not enabled. " +
        'Check: git config --show-scope --show-origin --get-all core.hooksPath',
    );
    return;
  }
  if (existing) {
    console.log(`setup-hooks: repaired core.hooksPath: '${existing}' -> '${HOOKS_PATH}'`);
  }
}

main().catch((error) => {
  // git is not installed: there are no hooks to run either.
  if (error.code === 'ENOENT') return;
  console.warn(
    `setup-hooks: could not configure core.hooksPath (${error.message.trim()}). ` +
      `To enable this repository's git hooks, run: ${MANUAL_FIX}`,
  );
});
