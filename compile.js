#!/usr/bin/env node

// Build the project: verify elm-pkg-js includes, regenerate the Elm function
// cheat sheet and LLM agent guide, run tests, compile.
// compile.sh and compile.ps1 delegate here so there is one source of truth.

const { execSync } = require('child_process');
const fs = require('fs');
const path = require('path');

function run(command, description) {
  console.log(description);
  try {
    execSync(command, { stdio: 'inherit', cwd: __dirname });
  } catch (error) {
    console.error(`Failed: ${description}`);
    process.exit(1);
  }
}

function checkElmPkgJsIncludes() {
  const pkgDir = path.join(__dirname, 'elm-pkg-js');
  const includesPath = path.join(__dirname, 'elm-pkg-js-includes.js');
  if (!fs.existsSync(pkgDir) || !fs.existsSync(includesPath)) {
    return;
  }
  const includesSrc = fs.readFileSync(includesPath, 'utf8');
  const jsFiles = fs.readdirSync(pkgDir).filter((f) => f.endsWith('.js'));
  const missing = jsFiles.filter((f) => !includesSrc.includes(`./elm-pkg-js/${f}`));
  if (missing.length > 0) {
    console.error(
      `elm-pkg-js-includes.js is missing production registrations for: ${missing.join(', ')}`
    );
    process.exit(1);
  }
}

console.log('Checking elm-pkg-js-includes.js...');
checkElmPkgJsIncludes();

const skillsValidator = path.join(__dirname, '.agents', 'skills', 'validate.mjs');
if (fs.existsSync(skillsValidator)) {
  run('node .agents/skills/validate.mjs', 'Validating agent skills...');
}

run(
  'node LLMBuildTools/gen-elm-functions.cjs --exclude src/Evergreen',
  'Generating Elm function documentation...'
);

run(
  'node scripts/node/generate-llm-guide.js',
  'Generating LLM agent guide...'
);

run('elm-test-rs --compiler lamdera', 'Running tests...');

run(
  'lamdera make src/Backend.elm src/Frontend.elm src/RPC.elm --output=/dev/null',
  'Compiling Lamdera...'
);

console.log('Build completed successfully!');
