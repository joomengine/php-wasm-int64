#!/usr/bin/env bash
# Keep the verified pin update reviewable even when Actions cannot open PRs.
set -Eeuo pipefail

[[ $UPDATE_BRANCH == maintenance/php-stable-patches && $UPDATE_BRANCH != "$DEFAULT_BRANCH" ]]
ref="refs/heads/$UPDATE_BRANCH"
bot_email='41898282+github-actions[bot]@users.noreply.github.com'
previous=$(git rev-parse --verify --quiet "refs/remotes/origin/$UPDATE_BRANCH" || :)
git add -- versions.json
if [[ -n $previous && $(git rev-parse "$previous^") == "$(git rev-parse HEAD)" ]] &&
    git diff --cached --quiet "$previous"; then
  # Reuse the existing SHA so each update gets only one validation run.
  sha=$previous
else
  # Only replace a merged tip or the bot's single pin commit on the default branch.
  if [[ -n $previous ]] && ! git merge-base --is-ancestor "$previous" HEAD; then
    if ! git merge-base --is-ancestor "$previous^" HEAD ||
        [[ $(git log -1 --format=%ce "$previous") != "$bot_email" ||
           $(git diff --name-only "$previous^" "$previous") != versions.json ]]; then
      echo "::error::Refusing to overwrite unrelated work on $UPDATE_BRANCH."
      exit 1
    fi
  fi
  git -c user.name='github-actions[bot]' -c user.email="$bot_email" \
    commit --only -m 'Update stable PHP source pins' -- versions.json
  sha=$(git rev-parse HEAD)
  git -c credential.helper='!gh auth git-credential' push --force-with-lease="$ref:$previous" origin "HEAD:$ref"
fi
printf 'sha=%s\n' "$sha" >> "$GITHUB_OUTPUT"

pulls="repos/$GITHUB_REPOSITORY/pulls"
open=$(gh api --method GET "$pulls" -f state=open -f base="$DEFAULT_BRANCH" \
  -f head="${GITHUB_REPOSITORY%%/*}:$UPDATE_BRANCH" --jq '.[0] | select(. != null) | [.number, .draft] | @tsv')
if [[ -n $open ]]; then
  read -r number draft <<< "$open"
  if [[ $draft == false && $sha != "$previous" ]]; then
    gh pr ready "$number" --undo --repo "$GITHUB_REPOSITORY"
  fi
  url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/pull/$number"
else
  body='Update the supported PHP lines using the official stable releases and exact php-src tag commits. The native patches applied successfully.

Review the complete build and runtime validation on this branch before merging. Distribution VERSION and release tags remain unchanged.'
  if ! url=$(gh api --method POST "$pulls" -f head="$UPDATE_BRANCH" -f base="$DEFAULT_BRANCH" \
      -f title='Update supported PHP versions to their latest stable patches' \
      -f body="$body" -F draft=true --jq .html_url 2>&1); then
    if [[ $url != *'GitHub Actions is not permitted to create or approve pull requests.'* ]]; then
      printf '%s\n' "$url" >&2
      exit 1
    fi
    url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/compare/$DEFAULT_BRANCH...$UPDATE_BRANCH?expand=1"
    echo "::warning::GitHub Actions cannot open a draft PR. Open it manually at $url"
  fi
fi
printf 'Review [the stable PHP updates](%s) at `%s` before merging.\n' "$url" "$sha" >> "$GITHUB_STEP_SUMMARY"
