#!/usr/bin/env bash
set -euo pipefail

SKILL_NAME="build-intellij-plugin-skill"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
STAGING_DIR="${ROOT_DIR}/dist/staging/${SKILL_NAME}"
OUTPUT_ZIP="${ROOT_DIR}/dist/${SKILL_NAME}.zip"

echo "Building Claude skill: ${SKILL_NAME}"

mkdir -p "${ROOT_DIR}/dist/staging"
rm -rf "${STAGING_DIR}"
rm -f "${OUTPUT_ZIP}"
mkdir -p "${STAGING_DIR}/resources"

cp "${SCRIPT_DIR}/Skill.md" "${STAGING_DIR}/Skill.md"
if [ -d "${SCRIPT_DIR}/resources" ]; then
  cp -R "${SCRIPT_DIR}/resources/." "${STAGING_DIR}/resources/"
fi

(cd "${ROOT_DIR}/dist/staging" && zip -qr "${OUTPUT_ZIP}" "${SKILL_NAME}")
rm -rf "${STAGING_DIR}"

echo "Done: ${OUTPUT_ZIP}"
echo ""
echo "Contents:"
unzip -l "${OUTPUT_ZIP}"

echo ""
echo "=== Setting up multi-agent symlinks ==="
bash "${SCRIPT_DIR}/../scripts/setup-agent-links.sh" "build-intellij-plugin"
