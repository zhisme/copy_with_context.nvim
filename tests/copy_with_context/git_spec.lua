-- Git utilities tests
-- luacheck: globals vim

-- Set up vim mock before requiring the module
_G.vim = {
  fn = {},
  v = {
    shell_error = 0,
  },
  list_extend = function(dst, src)
    for _, v in ipairs(src) do
      table.insert(dst, v)
    end
    return dst
  end,
}

-- Clear cached modules
package.loaded["copy_with_context.git"] = nil

local git = require("copy_with_context.git")

describe("Git utilities", function()
  local original_system, original_trim, original_shellescape, original_fnamemodify
  local original_executable, original_jobstart, original_jobwait, original_jobstop

  before_each(function()
    -- Save originals
    original_system = vim.fn.system
    original_trim = vim.fn.trim
    original_shellescape = vim.fn.shellescape
    original_fnamemodify = vim.fn.fnamemodify
    original_executable = vim.fn.executable
    original_jobstart = vim.fn.jobstart
    original_jobwait = vim.fn.jobwait
    original_jobstop = vim.fn.jobstop

    -- Fake git process. Most tests below set vim.fn.system to define what "git" prints on
    -- stdout and vim.v.shell_error to define its exit code. The jobstart shim runs that
    -- function and delivers the result the way jobstart with stdout_buffered does
    -- (a list of lines, last element "" after a trailing newline). It is a mock of
    -- :help jobstart / :help jobwait semantics, not real Neovim.
    local exit_codes = {}
    vim.fn.executable = function(_)
      return 1
    end
    vim.fn.jobstart = function(cmd, opts)
      local out = vim.fn.system(cmd)
      local data = {}
      for line in (out .. "\n"):gmatch("(.-)\n") do
        table.insert(data, line)
      end
      opts.on_stdout(1, data, "stdout")
      table.insert(exit_codes, vim.v.shell_error)
      return #exit_codes
    end
    vim.fn.jobwait = function(ids, _timeout)
      return { exit_codes[ids[1]] }
    end
    vim.fn.jobstop = function(_) end

    -- Set defaults
    vim.v.shell_error = 0
    vim.fn.system = function(_cmd)
      return ""
    end
    vim.fn.trim = function(s)
      if not s then
        return ""
      end
      return s:match("^%s*(.-)%s*$") or s
    end
    vim.fn.shellescape = function(s)
      return "'" .. s:gsub("'", "'\\''") .. "'"
    end
    vim.fn.fnamemodify = function(path, _mod)
      return path
    end
  end)

  after_each(function()
    -- Restore originals
    vim.fn.system = original_system
    vim.fn.trim = original_trim
    vim.fn.shellescape = original_shellescape
    vim.fn.fnamemodify = original_fnamemodify
    vim.fn.executable = original_executable
    vim.fn.jobstart = original_jobstart
    vim.fn.jobwait = original_jobwait
    vim.fn.jobstop = original_jobstop
  end)

  describe("is_git_repo", function()
    it("returns true when in a git repository", function()
      vim.fn.system = function(_cmd)
        return "true\n"
      end
      vim.v.shell_error = 0

      local result = git.is_git_repo()
      assert.is_true(result)
    end)

    it("returns false when not in a git repository", function()
      vim.fn.system = function(_cmd)
        return "fatal: not a git repository\n"
      end
      vim.v.shell_error = 128

      local result = git.is_git_repo()
      assert.is_false(result)
    end)
  end)

  describe("get_remote_url", function()
    it("returns origin remote URL", function()
      vim.fn.system = function(_cmd)
        return "origin\thttps://github.com/user/repo.git (fetch)\norigin\thttps://github.com/user/repo.git (push)\n"
      end
      vim.v.shell_error = 0

      local result = git.get_remote_url()
      assert.equals("https://github.com/user/repo.git", result)
    end)

    it("returns first remote if origin not available", function()
      vim.fn.system = function(_cmd)
        return "upstream\thttps://github.com/other/repo.git (fetch)\n"
          .. "upstream\thttps://github.com/other/repo.git (push)\n"
      end
      vim.v.shell_error = 0

      local result = git.get_remote_url()
      assert.equals("https://github.com/other/repo.git", result)
    end)

    it("returns nil when no remotes available", function()
      vim.fn.system = function(_cmd)
        return ""
      end
      vim.v.shell_error = 0

      local result = git.get_remote_url()
      assert.is_nil(result)
    end)

    it("returns nil on git error", function()
      vim.fn.system = function(_cmd)
        return "fatal: not a git repository\n"
      end
      vim.v.shell_error = 128

      local result = git.get_remote_url()
      assert.is_nil(result)
    end)
  end)

  describe("command invocation (no shell)", function()
    local calls

    local function record(output, code)
      calls = {}
      vim.fn.system = function(cmd)
        table.insert(calls, cmd)
        vim.v.shell_error = code
        return output
      end
    end

    local function assert_list_call(cmd)
      assert.is_equal("table", type(cmd))
      assert.is_equal("git", cmd[1])
      for _, arg in ipairs(cmd) do
        assert.is_nil(arg:find("2>", 1, true))
        assert.is_nil(arg:find("/dev/null", 1, true))
      end
    end

    it("is_git_repo passes a list", function()
      record("true\n", 0)
      assert.is_true(git.is_git_repo())
      assert_list_call(calls[1])
    end)

    it("get_remote_url passes a list", function()
      record("origin\thttps://github.com/u/r.git (fetch)\n", 0)
      assert.is_equal("https://github.com/u/r.git", git.get_remote_url())
      assert_list_call(calls[1])
    end)

    it("get_current_commit passes a list", function()
      record("abc123\n", 0)
      assert.is_equal("abc123", git.get_current_commit())
      assert_list_call(calls[1])
    end)

    it("get_file_git_path passes the path as a single unescaped argument", function()
      record("src/a b.lua\n", 0)
      assert.is_equal("src/a b.lua", git.get_file_git_path("C:\\repo\\src\\a b.lua"))
      assert_list_call(calls[1])
      assert.is_equal("C:\\repo\\src\\a b.lua", calls[1][#calls[1]])
    end)

    it("treats non-zero shell_error as nil even when stderr text is returned", function()
      record("fatal: not a git repository\n", 128)
      assert.is_false(git.is_git_repo())
      assert.is_nil(git.get_remote_url())
      assert.is_nil(git.get_current_commit())
      assert.is_nil(git.get_file_git_path("/tmp/x.lua"))
    end)
  end)

  describe("process handling", function()
    local function stub_job(opts)
      vim.fn.jobstart = function(_cmd, o)
        if opts.stdout then
          o.on_stdout(1, opts.stdout, "stdout")
        end
        if opts.stderr and o.on_stderr then
          o.on_stderr(1, opts.stderr, "stderr")
        end
        return 1
      end
      vim.fn.jobwait = function(_ids, _timeout)
        return { opts.exit or 0 }
      end
    end

    it("returns nil/false without raising when git is not executable", function()
      -- valid output is available, so only the executable check can produce nil
      vim.fn.system = function(_cmd)
        return "true\n"
      end
      vim.fn.executable = function(_)
        return 0
      end
      vim.fn.jobstart = function()
        error("E475: Invalid value for argument cmd: 'git' is not executable")
      end

      local ok = pcall(function()
        assert.is_false(git.is_git_repo())
        assert.is_nil(git.get_remote_url())
        assert.is_nil(git.get_current_commit())
        assert.is_nil(git.get_file_git_path("/tmp/x.lua"))
      end)
      assert.is_true(ok)
    end)

    it("returns nil when jobstart raises even though git looks executable", function()
      vim.fn.jobstart = function()
        error("E475: not executable")
      end
      assert.is_nil(git.get_current_commit())
    end)

    it("returns nil when jobstart reports failure to start", function()
      vim.fn.jobstart = function()
        return -1
      end
      assert.is_nil(git.get_current_commit())
    end)

    it("ignores stderr output on a successful command", function()
      stub_job({
        stdout = { "origin\thttps://github.com/u/r.git (fetch)", "" },
        stderr = { "warning: core.fsyncObjectFiles is deprecated", "" },
      })
      assert.is_equal("https://github.com/u/r.git", git.get_remote_url())

      stub_job({
        stdout = { "abc123", "" },
        stderr = { "warning: something", "" },
      })
      assert.is_equal("abc123", git.get_current_commit())

      stub_job({ stdout = { "true", "" }, stderr = { "warning: x", "" } })
      assert.is_true(git.is_git_repo())

      stub_job({ stdout = { "src/a.lua", "" }, stderr = { "warning: x", "" } })
      assert.is_equal("src/a.lua", git.get_file_git_path("/tmp/src/a.lua"))
    end)

    it("returns nil on non-zero exit and stops the job on timeout", function()
      local stopped = false
      vim.fn.jobstop = function(_)
        stopped = true
      end
      stub_job({ stdout = { "abc", "" }, exit = -1 })
      assert.is_nil(git.get_current_commit())
      assert.is_true(stopped)
    end)
  end)

  describe("parse_remote_url", function()
    it("parses HTTPS URL with .git", function()
      local result = git.parse_remote_url("https://github.com/user/repo.git")
      assert.same({ provider = "github.com", owner = "user", repo = "repo" }, result)
    end)

    it("parses HTTP URL with .git", function()
      local result = git.parse_remote_url("http://github.com/user/repo.git")
      assert.same({ provider = "github.com", owner = "user", repo = "repo" }, result)
    end)

    it("parses HTTPS URL without .git", function()
      local result = git.parse_remote_url("https://github.com/user/repo")
      assert.same({ provider = "github.com", owner = "user", repo = "repo" }, result)
    end)

    it("parses HTTP URL without .git", function()
      local result = git.parse_remote_url("http://github.com/user/repo")
      assert.same({ provider = "github.com", owner = "user", repo = "repo" }, result)
    end)

    it("parses SSH URL with .git", function()
      local result = git.parse_remote_url("git@github.com:user/repo.git")
      assert.same({ provider = "github.com", owner = "user", repo = "repo" }, result)
    end)

    it("parses SSH URL without .git", function()
      local result = git.parse_remote_url("git@github.com:user/repo")
      assert.same({ provider = "github.com", owner = "user", repo = "repo" }, result)
    end)

    it("parses git protocol URL with .git", function()
      local result = git.parse_remote_url("git://github.com/user/repo.git")
      assert.same({ provider = "github.com", owner = "user", repo = "repo" }, result)
    end)

    it("parses git protocol URL without .git", function()
      local result = git.parse_remote_url("git://github.com/user/repo")
      assert.same({ provider = "github.com", owner = "user", repo = "repo" }, result)
    end)

    it("parses GitLab URL with nested groups (HTTPS with .git)", function()
      local result = git.parse_remote_url("https://gitlab.example.com/frontend/web/dashboard.git")
      assert.same({
        provider = "gitlab.example.com",
        owner = "frontend/web",
        repo = "dashboard",
      }, result)
    end)

    it("parses GitLab URL with nested groups (SSH with .git)", function()
      local result = git.parse_remote_url("git@gitlab.example.com:backend/api/service.git")
      assert.same({
        provider = "gitlab.example.com",
        owner = "backend/api",
        repo = "service",
      }, result)
    end)

    it("parses GitLab URL with nested groups (HTTPS without .git)", function()
      local result = git.parse_remote_url("https://gitlab.company.com/team/subteam/project")
      assert.same({
        provider = "gitlab.company.com",
        owner = "team/subteam",
        repo = "project",
      }, result)
    end)

    it("parses GitLab URL with nested groups (SSH without .git)", function()
      local result = git.parse_remote_url("git@gitlab.company.com:team/subteam/project")
      assert.same({
        provider = "gitlab.company.com",
        owner = "team/subteam",
        repo = "project",
      }, result)
    end)

    it("parses GitHub Enterprise URL with nested paths", function()
      local result = git.parse_remote_url("https://github.enterprise.com/org/team/repo.git")
      assert.same({
        provider = "github.enterprise.com",
        owner = "org/team",
        repo = "repo",
      }, result)
    end)

    it("parses deeply nested group paths", function()
      local result = git.parse_remote_url("git@gitlab.com:group/subgroup/subsubgroup/project.git")
      assert.same({
        provider = "gitlab.com",
        owner = "group/subgroup/subsubgroup",
        repo = "project",
      }, result)
    end)

    describe("normalized URL forms", function()
      local cases = {
        {
          "ssh:// URL with .git",
          "ssh://git@github.com/user/repo.git",
          "github.com",
          "user",
          "repo",
        },
        {
          "ssh:// URL without .git",
          "ssh://git@github.com/user/repo",
          "github.com",
          "user",
          "repo",
        },
        {
          "ssh:// URL with port",
          "ssh://git@git.example.com:2222/user/repo.git",
          "git.example.com",
          "user",
          "repo",
        },
        {
          "ssh:// URL with nested groups",
          "ssh://git@gitlab.com/group/subgroup/repo.git",
          "gitlab.com",
          "group/subgroup",
          "repo",
        },
        {
          "HTTPS URL with trailing slash",
          "https://github.com/user/repo/",
          "github.com",
          "user",
          "repo",
        },
        {
          "HTTPS URL with .git and trailing slash",
          "https://github.com/user/repo.git/",
          "github.com",
          "user",
          "repo",
        },
        {
          "SSH URL with trailing slash",
          "git@github.com:user/repo/",
          "github.com",
          "user",
          "repo",
        },
        {
          "git:// URL with trailing slash",
          "git://github.com/user/repo/",
          "github.com",
          "user",
          "repo",
        },
        {
          "HTTPS URL with user and password",
          "https://x-access-token:ghp_xxx@github.com/owner/repo.git",
          "github.com",
          "owner",
          "repo",
        },
        {
          "HTTPS URL with user only",
          "https://ghp_xxx@github.com/owner/repo.git",
          "github.com",
          "owner",
          "repo",
        },
        {
          "HTTP URL with user and password",
          "http://user:secret@git.example.com/owner/repo",
          "git.example.com",
          "owner",
          "repo",
        },
        {
          "HTTPS URL with percent-encoded and colon characters in token",
          "https://oauth2:p%40ss%3Aw:rd@gitlab.com/group/subgroup/repo.git",
          "gitlab.com",
          "group/subgroup",
          "repo",
        },
        {
          "HTTPS URL with raw @ in password",
          "https://user:p@ss@github.com/owner/repo.git",
          "github.com",
          "owner",
          "repo",
        },
        {
          "HTTPS URL with credentials and trailing slash",
          "https://user:token@github.com/owner/repo/",
          "github.com",
          "owner",
          "repo",
        },
        {
          "ssh:// URL with user and password",
          "ssh://user:pass@github.com/owner/repo.git",
          "github.com",
          "owner",
          "repo",
        },
        {
          "ssh:// URL with user, password and port",
          "ssh://user:pass@git.example.com:2222/owner/repo.git",
          "git.example.com",
          "owner",
          "repo",
        },
        {
          "git:// URL with user and password",
          "git://user:pass@github.com/owner/repo.git",
          "github.com",
          "owner",
          "repo",
        },
      }

      for _, case in ipairs(cases) do
        it("parses " .. case[1], function()
          local result = git.parse_remote_url(case[2])
          assert.same({ provider = case[3], owner = case[4], repo = case[5] }, result)
        end)
      end
    end)

    it("never includes credentials in the provider", function()
      local result =
        git.parse_remote_url("https://x-access-token:ghp_xxx@github.com/owner/repo.git")
      assert.equals("github.com", result.provider)
      assert.is_nil(result.provider:find("@", 1, true))
      assert.is_nil(result.provider:find("ghp_xxx", 1, true))
    end)

    it("returns nil for invalid URL", function()
      local result = git.parse_remote_url("invalid-url")
      assert.is_nil(result)
    end)

    it("returns nil for nil input", function()
      local result = git.parse_remote_url(nil)
      assert.is_nil(result)
    end)
  end)

  describe("get_current_commit", function()
    it("returns commit SHA", function()
      vim.fn.system = function(_cmd)
        return "abc123def456\n"
      end
      vim.v.shell_error = 0

      local result = git.get_current_commit()
      assert.equals("abc123def456", result)
    end)

    it("returns nil on git error", function()
      vim.fn.system = function(_cmd)
        return "fatal: not a git repository\n"
      end
      vim.v.shell_error = 128

      local result = git.get_current_commit()
      assert.is_nil(result)
    end)
  end)

  describe("get_file_git_path", function()
    it("returns repo-relative path", function()
      vim.fn.system = function(_cmd)
        return "lua/copy_with_context/git.lua\n"
      end
      vim.v.shell_error = 0

      local result = git.get_file_git_path("/home/user/project/lua/copy_with_context/git.lua")
      assert.equals("lua/copy_with_context/git.lua", result)
    end)

    it("converts relative path to absolute before querying git", function()
      vim.fn.system = function(_cmd)
        return "lua/test.lua\n"
      end
      vim.fn.fnamemodify = function(path, _mod)
        return "/home/user/project/" .. path
      end
      vim.v.shell_error = 0

      local result = git.get_file_git_path("lua/test.lua")
      assert.equals("lua/test.lua", result)
    end)

    it("converts Windows backslashes to forward slashes", function()
      vim.fn.system = function(_cmd)
        return "lua\\copy_with_context\\git.lua\n"
      end
      vim.v.shell_error = 0

      local result = git.get_file_git_path("C:\\project\\lua\\copy_with_context\\git.lua")
      assert.equals("lua/copy_with_context/git.lua", result)
    end)

    it("returns nil for untracked file", function()
      vim.fn.system = function(_cmd)
        return ""
      end
      vim.v.shell_error = 128

      local result = git.get_file_git_path("/home/user/project/untracked.lua")
      assert.is_nil(result)
    end)
  end)

  describe("get_git_info", function()
    local orig_is_git_repo, orig_get_remote_url, orig_get_current_commit, orig_get_file_git_path

    before_each(function()
      -- Save originals
      orig_is_git_repo = git.is_git_repo
      orig_get_remote_url = git.get_remote_url
      orig_get_current_commit = git.get_current_commit
      orig_get_file_git_path = git.get_file_git_path
    end)

    after_each(function()
      -- Restore originals
      git.is_git_repo = orig_is_git_repo
      git.get_remote_url = orig_get_remote_url
      git.get_current_commit = orig_get_current_commit
      git.get_file_git_path = orig_get_file_git_path
    end)

    it("returns complete git info", function()
      -- Mock functions
      git.is_git_repo = function()
        return true
      end
      git.get_remote_url = function()
        return "https://github.com/user/repo.git"
      end
      git.get_current_commit = function()
        return "abc123def456"
      end
      git.get_file_git_path = function(_path)
        return "lua/file.lua"
      end

      local result = git.get_git_info("/home/user/project/lua/file.lua")

      assert.same({
        provider = "github.com",
        owner = "user",
        repo = "repo",
        commit = "abc123def456",
        file_path = "lua/file.lua",
      }, result)
    end)

    it("returns nil when not in git repo", function()
      git.is_git_repo = function()
        return false
      end

      local result = git.get_git_info("/home/user/project/file.lua")
      assert.is_nil(result)
    end)

    it("returns nil when remote URL not available", function()
      git.is_git_repo = function()
        return true
      end
      git.get_remote_url = function()
        return nil
      end

      local result = git.get_git_info("/home/user/project/file.lua")
      assert.is_nil(result)
    end)

    it("returns nil when remote URL cannot be parsed", function()
      git.is_git_repo = function()
        return true
      end
      git.get_remote_url = function()
        return "invalid-url-format"
      end

      local result = git.get_git_info("/home/user/project/file.lua")
      assert.is_nil(result)
    end)

    it("returns nil when commit is not available", function()
      git.is_git_repo = function()
        return true
      end
      git.get_remote_url = function()
        return "https://github.com/user/repo.git"
      end
      git.get_current_commit = function()
        return nil
      end

      local result = git.get_git_info("/home/user/project/file.lua")
      assert.is_nil(result)
    end)

    it("returns nil when file git path is not available", function()
      git.is_git_repo = function()
        return true
      end
      git.get_remote_url = function()
        return "https://github.com/user/repo.git"
      end
      git.get_current_commit = function()
        return "abc123"
      end
      git.get_file_git_path = function(_path)
        return nil
      end

      local result = git.get_git_info("/home/user/project/file.lua")
      assert.is_nil(result)
    end)
  end)

  describe("get_file_git_path with relative paths", function()
    it("converts relative path to absolute before calling git", function()
      local fnamemodify_called = false
      local mod_value = nil
      vim.fn.fnamemodify = function(path, mod)
        fnamemodify_called = true
        mod_value = mod
        return "/home/user/project/" .. path
      end
      vim.fn.system = function(_cmd)
        return "lua/file.lua\n"
      end
      vim.v.shell_error = 0

      local result = git.get_file_git_path("lua/file.lua")
      assert.is_true(fnamemodify_called)
      assert.equals(":p", mod_value)
      assert.equals("lua/file.lua", result)
    end)
  end)
end)
