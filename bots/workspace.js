// The folder a bot works in. OpenCode treats a directory as a project; the session created inside it shows under
// that project in the sidebar. The agent file and MEMORY.md stay where agentfile.js writes them.
//
// Process.RunAsync returns a Promise here, so defaultRoot and ensure are async (the Luau versions yielded).

const AgentFile = require("./agentfile");
const Model = require("./model");

const W = {};

const ENSURE = "New-Item -ItemType Directory -Force -Path $env:BOT_DIR | Out-Null";

// Lua's string.lower only changes ASCII letters.
function asciiLower(text) {
  return text.replace(/[A-Z]+/g, (match) => match.toLowerCase());
}

// Returns [reason, stdout]: reason is undefined when the process succeeded.
async function run(process, script, env) {
  const out = await process.RunAsync({
    program: "powershell",
    args: ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script],
    env,
    timeout: 20,
  });
  if (out.ok) {
    return [undefined, out.stdout];
  }
  let reason = out.error;
  if (reason == null || reason === "") {
    reason = out.stderr.slice(0, 200);
  }
  return [reason, ""];
}

W.same = function same(a, b) {
  function norm(path) {
    let p = path.replace(/\//g, "\\");
    p = p.replace(/\\+$/, "");
    return asciiLower(p);
  }
  return norm(a) === norm(b);
};

W.isAbsolute = function isAbsolute(path) {
  if (/^[A-Za-z]:[\\/]/.test(path)) {
    return true;
  }
  return path.slice(0, 2) === "\\\\" || path.slice(0, 2) === "//";
};

W.join = function join(root, child) {
  const last = root.slice(-1);
  if (last === "\\" || last === "/") {
    return root + child;
  }
  return root + "\\" + child;
};

// A folder name safe to append under the bots root: the agent id, which is a slug.
W.safeChild = function safeChild(name) {
  return /^[A-Za-z0-9\-]+$/.test(name);
};

W.defaultRoot = async function defaultRoot(process) {
  const home = await AgentFile.home(process);
  if (home === "") {
    return "";
  }
  return home + "\\OpenCode Bots";
};

// Creates `path` and any missing parent. The path travels in the environment, not inside the script.
// Returns the error text, or undefined.
W.ensure = async function ensure(process, path) {
  if (path === "" || path.includes("\n") || path.includes("\r")) {
    return "bad path";
  }
  const [err] = await run(process, ENSURE, { BOT_DIR: path });
  return err;
};

W.trim = function trim(path) {
  let text = Model.trim(path);
  text = text.replace(/[\\/]+$/, "");
  return text;
};

module.exports = W;
