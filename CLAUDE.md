# Tejente

The application is the Elixir umbrella in `tejente/`: paths in the guide below and its commands are relative to that folder.

@tejente/CLAUDE.md

## Planning

To review ideas (works of the muse network) and turn them into sprints, use the `sprint-planning` skill.

## Documentation commits

Documentation is committed directly on `dev`, with no branch and no pull request, so CI does not run for it
(CI runs only on pull requests). It covers Markdown under `docs/` and `tejente/docs/`, the `README` and
`CLAUDE.md` files and the skills' `SKILL.md`. Use a `docs:` subject. A change that also touches code,
configuration or workflows goes through a pull request. `member_tool_test.exs` reads some of these files under
`tejente/`: run it before committing a change to them.
