-- Git utilities for repository information and URL generation

local M = {}

-- All helpers go through run_git, which starts git with an argv list via jobstart:
-- no shell (so no cmd.exe vs sh quoting or redirection issues) and only stdout is
-- captured, so stderr warnings on a successful command never reach the parsers.
-- run_git returns stdout, or nil if git is missing, fails to start, times out or exits non-zero.

local GIT_TIMEOUT_MS = 5000

local function run_git(args)
  if vim.fn.executable("git") ~= 1 then
    return nil
  end

  local lines = {}
  local ok, job = pcall(vim.fn.jobstart, vim.list_extend({ "git" }, args), {
    stdout_buffered = true,
    on_stdout = function(_, data)
      lines = data or {}
    end,
  })
  if not ok or type(job) ~= "number" or job <= 0 then
    return nil
  end

  local status = vim.fn.jobwait({ job }, GIT_TIMEOUT_MS)[1]
  if status ~= 0 then
    if status == -1 then
      pcall(vim.fn.jobstop, job)
    end
    return nil
  end

  return table.concat(lines, "\n")
end

-- Check if current file is in a git repository
function M.is_git_repo()
  local result = run_git({ "rev-parse", "--is-inside-work-tree" })
  return result ~= nil and vim.fn.trim(result) == "true"
end

-- Get the remote URL (prefer 'origin', fallback to first available)
function M.get_remote_url()
  local result = run_git({ "remote", "-v" })
  if not result or result == "" then
    return nil
  end

  -- Parse remote output
  -- Format: "origin  https://github.com/user/repo.git (fetch)"
  -- Prefer 'origin' remote
  local origin_url = result:match("origin%s+([^%s]+)%s+%(fetch%)")
  if origin_url then
    return origin_url
  end

  -- Fallback to first available remote
  local first_url = result:match("^[^%s]+%s+([^%s]+)%s+%(fetch%)")
  return first_url
end

-- Normalize a remote URL so the parsers below only see one shape per protocol:
-- strips credentials (user[:password]@) from scheme URLs, strips trailing slashes
-- and rewrites ssh://[user@]host[:port]/path to git@host:path
local function normalize_remote_url(url)
  url = url:gsub("/+$", "")

  -- Drop userinfo from the authority of scheme URLs so credentials never reach the
  -- provider string. The greedy match runs up to the last "@" before the first "/".
  -- scp-like git@host:path has no scheme and is left alone.
  local scheme, rest = url:match("^(%a[%w+.-]*://)(.*)$")
  if scheme then
    local authority, tail = rest:match("^([^/]*)(.*)$")
    url = scheme .. authority:gsub("^.*@", "") .. tail
  end

  local host, path = url:match("^ssh://[^/@]+@([^/]+)/(.+)$")
  if not host then
    host, path = url:match("^ssh://([^/@]+)/(.+)$")
  end
  if host and path then
    host = host:gsub(":%d+$", "")
    return "git@" .. host .. ":" .. path
  end

  return url
end

-- Parse remote URL to extract provider, owner, and repo
-- Supports HTTPS, SSH (scp-like and ssh://), and git:// formats
-- Tolerates trailing slashes and an explicit port in ssh:// URLs
-- Handles nested groups (e.g., gitlab.com/group/subgroup/repo)
function M.parse_remote_url(url)
  if not url then
    return nil
  end

  url = normalize_remote_url(url)

  local provider, path

  -- HTTPS: https://github.com/user/repo.git or https://gitlab.com/group/subgroup/repo.git
  provider, path = url:match("https?://([^/]+)/(.+)%.git$")
  if provider and path then
    local owner, repo = path:match("(.+)/([^/]+)$")
    if owner and repo then
      return { provider = provider, owner = owner, repo = repo }
    end
  end

  -- HTTPS without .git: https://github.com/user/repo
  provider, path = url:match("https?://([^/]+)/(.+)$")
  if provider and path then
    local owner, repo = path:match("(.+)/([^/]+)$")
    if owner and repo then
      return { provider = provider, owner = owner, repo = repo }
    end
  end

  -- SSH: git@github.com:user/repo.git or git@gitlab.com:group/subgroup/repo.git
  provider, path = url:match("git@([^:]+):(.+)%.git$")
  if provider and path then
    local owner, repo = path:match("(.+)/([^/]+)$")
    if owner and repo then
      return { provider = provider, owner = owner, repo = repo }
    end
  end

  -- SSH without .git: git@github.com:user/repo
  provider, path = url:match("git@([^:]+):(.+)$")
  if provider and path then
    local owner, repo = path:match("(.+)/([^/]+)$")
    if owner and repo then
      return { provider = provider, owner = owner, repo = repo }
    end
  end

  -- git protocol: git://github.com/user/repo.git
  provider, path = url:match("git://([^/]+)/(.+)%.git$")
  if provider and path then
    local owner, repo = path:match("(.+)/([^/]+)$")
    if owner and repo then
      return { provider = provider, owner = owner, repo = repo }
    end
  end

  -- git protocol without .git: git://github.com/user/repo
  provider, path = url:match("git://([^/]+)/(.+)$")
  if provider and path then
    local owner, repo = path:match("(.+)/([^/]+)$")
    if owner and repo then
      return { provider = provider, owner = owner, repo = repo }
    end
  end

  return nil
end

-- Get current commit SHA (full 40 characters)
function M.get_current_commit()
  local result = run_git({ "rev-parse", "HEAD" })
  if not result then
    return nil
  end
  return vim.fn.trim(result)
end

-- Convert absolute path to repo-relative path
function M.get_file_git_path(file_path)
  -- Get the absolute path if not already absolute
  local abs_path = file_path
  if not file_path:match("^/") and not file_path:match("^%a:") then
    abs_path = vim.fn.fnamemodify(file_path, ":p")
  end

  local result = run_git({ "ls-files", "--full-name", abs_path })
  if not result or result == "" then
    return nil
  end

  local git_path = vim.fn.trim(result)

  -- Convert Windows backslashes to forward slashes
  git_path = git_path:gsub("\\", "/")

  return git_path
end

-- Aggregate function to get all git info for a file
-- Returns: {provider="github.com", owner="user", repo="repo", commit="abc123", file_path="path/to/file"}
-- Returns nil if not in git repo or any step fails
function M.get_git_info(file_path)
  if not M.is_git_repo() then
    return nil
  end

  local remote_url = M.get_remote_url()
  if not remote_url then
    return nil
  end

  local parsed = M.parse_remote_url(remote_url)
  if not parsed then
    return nil
  end

  local commit = M.get_current_commit()
  if not commit then
    return nil
  end

  local git_path = M.get_file_git_path(file_path)
  if not git_path then
    return nil
  end

  return {
    provider = parsed.provider,
    owner = parsed.owner,
    repo = parsed.repo,
    commit = commit,
    file_path = git_path,
  }
end

return M
