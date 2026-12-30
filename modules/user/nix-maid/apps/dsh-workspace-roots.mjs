import { realpathSync, statSync } from 'node:fs'

/**
 * Reconcile saved workspace environment resources for a related project group:
 * any workspace whose main directory is in `config.directories` gets every other
 * group directory appended to its environment `resources`. `dsh-session-environment`
 * then grants `workspace-write` under those directories (and lists them to the model)
 * for sessions following the environment and their subagents, without moving cwd
 * or relaxing approval policy.
 */
export const name = 'neg-workspace-roots'

export const inject = ['workspaceRegistry']

function physicalDir(path) {
  if (typeof path !== 'string' || path === '') return undefined
  try {
    const physical = realpathSync(path)
    return statSync(physical).isDirectory() ? physical : undefined
  } catch {
    return undefined
  }
}

export async function apply(ctx, config) {
  const registry = ctx.get('workspaceRegistry')
  const environments = registry?.environments
  if (environments === undefined || typeof registry.list !== 'function') return

  const group = []
  const groupSet = new Set()
  for (const candidate of config?.directories ?? []) {
    const dir = physicalDir(candidate)
    if (dir !== undefined && !groupSet.has(dir)) {
      groupSet.add(dir)
      group.push(dir)
    }
  }
  if (group.length === 0) return

  for (const workspace of registry.list()) {
    const envId = workspace.defaultEnvironmentId
    let current
    let mainDir
    try {
      current = environments.get(envId)?.resources
      mainDir = environments.mainDirectory(envId)
    } catch (error) {
      ctx.logger.warn(`${name}: cannot read environment ${String(envId)}: ${String(error)}`)
      continue
    }
    if (!Array.isArray(current) || current.length === 0) continue
    // Only workspaces rooted in the group join it; unrelated workspaces keep their roots.
    if (!groupSet.has(physicalDir(mainDir))) continue

    // Keep existing order and manual /workspace add-dir entries; resources[0] stays main.
    const known = new Set()
    for (const resource of current) {
      known.add(resource.path)
      const physical = physicalDir(resource.path)
      if (physical !== undefined) known.add(physical)
    }
    const merged = current.map(resource => ({ kind: 'dir', path: resource.path }))
    for (const dir of group) {
      if (known.has(dir)) continue
      known.add(dir)
      merged.push({ kind: 'dir', path: dir })
    }
    if (merged.length === current.length) continue

    try {
      await environments.setResources(envId, merged)
      ctx.logger.info(
        `${name}: added ${merged.length - current.length} project directories to workspace ${JSON.stringify(workspace.title)}`,
      )
    } catch (error) {
      ctx.logger.warn(`${name}: setResources failed for ${JSON.stringify(workspace.title)}: ${String(error)}`)
    }
  }
}
