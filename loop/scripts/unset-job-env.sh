# Sourced first by every bash scripts/test-*.sh (#1206). Builders, reviewers
# and ops run the tests inside their own jobs; without this the job's slot,
# role, sandbox user and tokens change what the scripts under test do.
# SANDBOX_TEST_REQUIRED is CI's input to test-sandbox.sh, so it stays.
for v in "${!AGENT_@}" "${!PRODUCT_@}" "${!OPS_@}" "${!OLLAMA_@}" "${!SANDBOX_@}" "${!CHECKS_@}" \
    MODEL_TIMEOUT GH_TOKEN GITHUB_TOKEN CI_TOKEN CLAUDE_CODE_OAUTH_TOKEN GITHUB_REPOSITORY GITHUB_RUN_ID; do
  [ "$v" = SANDBOX_TEST_REQUIRED ] || unset "$v"
done
unset v
