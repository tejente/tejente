/**
 * Conventional commit rules for this repository.
 * See CONTRIBUTING.md for the commit types, PR title rules and the local
 * validation command. The config is small on purpose: the Elixir build does
 * not depend on Node.
 *
 * @type {import('@commitlint/types').UserConfig}
 */
module.exports = {
  extends: ["@commitlint/config-conventional"],
  rules: {
    "header-max-length": [2, "always", 100],
  },
};
