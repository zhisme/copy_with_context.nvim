-- GitLab provider for URL generation

local M = {}

M.name = "gitlab"

-- Check if this provider handles the given domain
-- GitLab.com, self-hosted gitlab.<domain> hosts, or *.gitlab.com
function M.matches(domain)
  return domain == "gitlab.com"
    or domain:match("^gitlab%.") ~= nil
    or domain:match("%.gitlab%.com$") ~= nil
end

-- Build URL for GitLab
-- Format: https://gitlab.com/{owner}/{repo}/-/blob/{commit_sha}/{file_path}#L{start}[-{end}]
function M.build_url(git_info, line_start, line_end)
  local base_url = string.format(
    "https://%s/%s/%s/-/blob/%s/%s",
    git_info.provider,
    git_info.owner,
    git_info.repo,
    git_info.commit,
    git_info.file_path
  )

  -- Add line fragment
  if line_start == line_end then
    return base_url .. "#L" .. line_start
  else
    return base_url .. "#L" .. line_start .. "-" .. line_end
  end
end

return M
