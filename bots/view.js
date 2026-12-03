const Utf8 = require("./utf8");
// The Bots UI: the icon-only animated bots in the left sidebar, the new-bot dialog and the settings page.
// The per-bot settings panel is panel.js. Chat lives in the main OpenCode session view (Layout:OpenSession).
//
// `view.Handler(fn)` is an identity helper in the Rune typings (plain functions may be passed directly), so the
// handlers here are plain functions. The `view` object is still passed through to the panel helpers.

const ui = require("@opencode/ui");
const Model = require("./model");
const Chat = require("./chat");
const Sprite = require("./sprite");
const Avatar = require("./avatar");
const Panel = require("./panel");
const Workspace = require("./workspace");

const V = {};

let deps = null;

const HEAD = Object.freeze({ w: "full", h: 52, px: 12, gap: 10, align: "center" });
const ROOT = Object.freeze({ grow: 1, h: "full", minH: 0 });

// Icon-only tiles: the avatar is the whole target, so it runs larger than a normal sidebar icon. The numbers are the
// avatar's own size; the tile adds a 2-point pad for the pointer's sake (the tile has no plate of its own).
const SIZES = { small: 32, medium: 48, large: 60 };

const draft = { avatar: "cat", material: "solid", color: "#f8a01c", model: "", permission: "ask", base: "build", busy: false };
let draftEditors = null; // { name, description, instructions } editors, created on first render
let rootEditor = null;

// Host clock for the animation time (the Luau used os.clock()).
function clockNow() {
  return Utf8.clock();
}

function compareValues(x, y) {
  return x < y ? -1 : x > y ? 1 : 0;
}

function folderPicker() {
  let workspace;
  try {
    workspace = deps.ctx.GetService("Workspace");
  } catch (e) {
    return false;
  }
  if (workspace == null) {
    return false;
  }
  return typeof workspace.PickDirectoryAsync === "function";
}

function sortedBots() {
  const list = [];
  // getBots() is a map keyed by bot id (Luau pairs), not an array.
  for (const bot of Object.values(deps.getBots() ?? {})) {
    list.push(bot);
  }
  list.sort((a, b) => {
    const aAt = a.createdAt ?? 0;
    const bAt = b.createdAt ?? 0;
    if (aAt !== bAt) {
      return compareValues(aAt, bAt);
    }
    const aName = a.name ?? a.id ?? "";
    const bName = b.name ?? b.id ?? "";
    if (aName !== bName) {
      return compareValues(aName, bName);
    }
    return compareValues(a.id ?? "", b.id ?? "");
  });
  return list;
}

// Older or hand-edited records may lack the look fields: fall back to the same rig and palette the new-bot dialog uses.
// Returns [avatarId, color].
function avatarAndColor(bot) {
  const avatarId = bot.avatarId ?? "cat";
  return [avatarId, bot.color ?? Avatar.defaultColor(avatarId)];
}

// One bot: the animated avatar and nothing else (name in the tooltip). A grid of hover cells over it lets the eyes
// follow the pointer, since Rune reports only enter and leave. The grid reaches past the tile (a negative pin, no layout
// space) so the bot notices the pointer in the space around it, not only on its own pixels. Press opens its session.
const CELLS_X = [-1, -0.5, 0, 0.5, 1];
const CELLS_Y = [-1, 0, 1];

function botTile(view, bot, size, order, master) {
  const [state, age, blend] = deps.animation(bot);
  const follow = deps.getPrefs().followPointer !== false;
  const press = () => {
    deps.bumpBot(bot.id);
    deps.openChat(bot);
  };
  const overlay = [];
  if (follow) {
    const rows = [];
    for (const gy of CELLS_Y) {
      const cells = [];
      for (const gx of CELLS_X) {
        cells.push(ui.box({
          key: String(gx) + ":" + String(gy),
          grow: 1,
          h: "full",
          onHover: (event) => {
            if (event.entered) {
              // Looking down tips the view below the body, where the stacked slices show their backs: keep it shallow.
              deps.setHover(bot.id, gx, gy > 0 ? 0.3 : gy * 0.8);
            } else {
              deps.clearHover(bot.id);
            }
          },
        }));
      }
      rows.push(ui.row({ key: "r" + String(gy), grow: 1, w: "full" }, cells));
    }
    overlay.push(ui.col({ key: "cells", pin: { left: 0, right: 0, top: 0, bottom: 0 } }, rows));
  }
  const [avatarId, color] = avatarAndColor(bot);
  const sprite = Sprite.node({
    key: "sprite",
    avatar: avatarId,
    material: bot.material ?? "solid",
    color,
    state,
    age,
    blend,
    gaze: deps.gazeFor(bot, order),
    size,
    t: clockNow(),
    pad: 2,
    // Fill the tile with the art: the drawing floats in a margin of its own inside the SVG, which reads as empty
    // space under the bot. Drawing 1.1x and clipping that margin fixes it without touching a pose.
    zoom: 1.1,
    label: bot.name,
  });
  const children = [sprite];
  // The avatar's own working pose is intentionally subtle; a pulsing dot makes busy
  // visible at sidebar sizes without changing the vendored Open Bot Avatar motion.
  if (state === "thinking" || state === "working") {
    const dot = size >= 60 ? 8 : size <= 32 ? 5 : 6;
    const pulse = 0.45 + 0.55 * (0.5 + 0.5 * Math.sin(clockNow() * 5.5));
    children.push(ui.box({
      key: "busy",
      pin: { bottom: 0, right: 0 },
      w: dot,
      h: dot,
      radius: dot / 2,
      fill: state === "thinking" ? "status-warning" : "accent",
      opacity: pulse,
      help: deps.t("status." + state),
    }));
  }
  for (const node of overlay) {
    children.push(node);
  }
  // The master bot carries a small star at the tile's top-right, the one mark the sidebar adds. It is pinned (it takes
  // no layout space) and repeats the tile's press, so the corner is still part of the bot.
  if (master) {
    const badge = size >= 60 ? 14 : size <= 32 ? 10 : 12;
    children.push(ui.box({
      key: "master",
      pin: { top: 0, right: 0 },
      w: badge,
      h: badge,
      align: "center",
      justify: "center",
      onPress: press,
      help: deps.t("team.main"),
      label: deps.t("team.main"),
    }, [ui.icon("star", { size: badge - 3, color: "text-strong" })]));
  }
  // No fill, no border and no hover plate: the avatar itself is the row and floats on the sidebar. The pointer's
  // feedback is the gaze (the eyes follow it) and the tooltip.
  // Fixed to the sprite's own box: the hover grid reaches past it (a negative pin), and an auto-sized frame would
  // grow to the grid and leave a hole in the row around each bot.
  const box = size + 4;
  return ui.frame({
    key: bot.id,
    w: box,
    h: box,
    help: bot.name,
    label: bot.name,
    onPress: press,
    onHover: (event) => {
      if (!event.entered) {
        deps.setHover(null);
      } else if (!follow) {
        deps.setHover(bot.id, 0, 0);
      }
    },
  }, children);
}

function sidebar(view, _props) {
  deps.animVersion();
  const list = sortedBots();
  const prefs = deps.getPrefs();
  const size = SIZES[prefs.sidebarSize ?? "medium"] ?? SIZES.medium;
  const order = [];
  for (const bot of list) {
    order.push(bot.id);
  }
  const tiles = [];
  // A fleet with no explicit main (or freshly recreated bots) still has a face for the role: the oldest bot wears
  // the star until the Team tab names another one.
  const mainId = prefs.mainBot;
  const fallbackMain = mainId == null && list.length > 0 ? list[0].id : null;
  for (const bot of list) {
    const master = deps.isMain(bot) || (fallbackMain !== null && bot.id === fallbackMain);
    tiles.push(botTile(view, bot, size, order, master));
  }
  if (list.length === 0) {
    tiles.push(ui.button({
      key: "add",
      icon: "plus",
      text: deps.t("sidebar.add"),
      variant: "ghost",
      onPress: () => {
        deps.ctx.GetService("Dialog").Open("new");
      },
    }));
  }
  // One horizontal line of bots, as the fleet is meant to read: no wrap, so the section's height never depends on
  // a measured width. Past the section's width the row scrolls sideways instead of pushing Sessions down.
  const gap = size >= 60 ? 6 : 4;
  // The eyes follow the pointer across the whole bots section, not only on a tile: one grid behind everything,
  // pinned to the section (it takes no room of its own), so the spaces around and between the bots count too.
  const bandRows = [];
  if (prefs.followPointer !== false && tiles.length > 0) {
    for (const gy of CELLS_Y) {
      const cells = [];
      for (const gx of CELLS_X) {
        const key = "b" + String(gx) + ":" + String(gy);
        cells.push(ui.box({
          key,
          grow: 1,
          h: "full",
          onHover: (event) => {
            if (event.entered) {
              deps.setBand(gx, gy > 0 ? 0.3 : gy * 0.7, key);
            } else {
              deps.setBand(null, null, key);
            }
          },
        }));
      }
      bandRows.push(ui.row({ key: "br" + String(gy), grow: 1, w: "full" }, cells));
    }
  }
  return ui.col({ w: "full", gap: 0 }, [
    bandRows.length > 0
      ? ui.col({ key: "band", pin: { left: 0, right: 0, top: 0, bottom: 0 } }, bandRows)
      : ui.box({ key: "band", w: 0, h: 0 }),
    ui.text(deps.t("sidebar.title"), { size: 11, weight: "semibold", color: "text-weaker", px: 10, pt: 4 }),
    ui.row({ w: "full", gap, px: 6, pt: 2, pb: 0, align: "center", scrollX: true }, tiles),
  ]);
}

function newDialog(view, _props) {
  deps.animVersion();
  deps.changed.Version();
  if (draftEditors === null) {
    draftEditors = {
      name: deps.ctx.CreateEditor(""),
      description: deps.ctx.CreateEditor(""),
      instructions: deps.ctx.CreateEditor(""),
    };
  }
  const editors = draftEditors;
  const dialog = deps.ctx.GetService("Dialog");
  return ui.col({ gap: 12, pad: 18 }, [
    ui.row({ gap: 14, align: "center" }, [
      Sprite.node({ key: "preview", avatar: draft.avatar, material: draft.material, color: draft.color, state: "idle", age: 0, size: 64, t: clockNow(), pad: 4 }),
      ui.col({ grow: 1, gap: 4 }, [
        ui.text(deps.t("new.title"), { size: 15, weight: "semibold", color: "text-strong" }),
        ui.text(deps.t("new.description"), { size: 12, color: "text-weak", wrap: true }),
      ]),
    ]),
    ui.field({ key: "name", editor: editors.name, placeholder: deps.t("config.name") }),
    ui.field({ key: "description", editor: editors.description, placeholder: deps.t("config.description") }),
    Panel.multilineField(view, "instructions", editors.instructions, 96, deps.t("config.instructions.placeholder")),
    Panel.avatarGrid(view, draft.avatar, draft.material, draft.color, (id) => {
      draft.avatar = id;
      draft.color = Avatar.defaultColor(id);
      deps.changed.Fire();
    }),
    Panel.materialChips(view, draft.material, (material) => {
      draft.material = material;
      deps.changed.Fire();
    }),
    Panel.swatches(view, draft.color, (hex) => {
      draft.color = hex;
      deps.changed.Fire();
    }),
    ui.row({ gap: 8, align: "center" }, [
      ui.text(deps.t("new.base"), { size: 12, color: "text-weak" }),
      ui.select({
        key: "base",
        value: draft.base,
        options: [
          { value: "build", label: deps.t("new.base.build") },
          { value: "plan", label: deps.t("new.base.plan") },
        ],
        onChange: (event) => {
          const previous = draft.base;
          draft.base = event.value ?? "build";
          if (draft.base === "plan") {
            draft.permission = "readonly";
          } else if (previous === "plan" && draft.permission === "readonly") {
            draft.permission = "ask";
          }
          deps.changed.Fire();
        },
      }),
      ui.select({
        key: "model",
        value: draft.model,
        options: Panel.modelOptions(),
        grow: 1,
        onChange: (event) => {
          draft.model = event.value ?? "";
          deps.changed.Fire();
        },
      }),
      ui.select({
        key: "permission",
        value: draft.permission,
        options: Panel.permissionOptions(),
        onChange: (event) => {
          draft.permission = event.value ?? "ask";
          deps.changed.Fire();
        },
      }),
    ]),
    ui.row({ gap: 8, justify: "end" }, [
      ui.button({
        text: draft.busy ? deps.t("new.creating") : deps.t("new.create"),
        variant: "primary",
        loading: draft.busy,
        onPress: async () => {
          const name = Model.trim(editors.name.Text());
          if (name === "") {
            deps.toast.Show({ title: deps.t("toast.error"), description: deps.t("new.nameRequired"), variant: "error" });
            return;
          }
          if (draft.busy) {
            return;
          }
          draft.busy = true;
          deps.changed.Fire();
          const made = await deps.createBot({
            name,
            description: Model.oneLine(editors.description.Text()),
            instructions: Model.trim(editors.instructions.Text()),
            model: draft.model,
            permission: draft.permission,
            base: draft.base,
            avatarId: draft.avatar,
            color: draft.color,
            material: draft.material,
          });
          draft.busy = false;
          deps.changed.Fire();
          if (made != null) {
            editors.name.SetText("");
            editors.description.SetText("");
            editors.instructions.SetText("");
            dialog.Close();
            deps.openChat(made);
          }
        },
      }),
    ]),
  ]);
}

function gallery() {
  const rows = [];
  const avatars = Model.AVATARS;
  for (let i = 0; i < avatars.length; i += 8) {
    const items = [];
    for (let j = i; j <= Math.min(i + 7, avatars.length - 1); j++) {
      const id = avatars[j];
      items.push(Sprite.node({ key: id, avatar: id, material: "solid", color: Avatar.defaultColor(id), state: "idle", age: 0, size: 36, t: 0, still: true, label: Avatar.name(id), help: Avatar.name(id) }));
    }
    rows.push(ui.row({ key: "row" + String(i + 1), gap: 2 }, items));
  }
  return ui.col({ gap: 2 }, rows);
}

function settings(view, _props) {
  const prefs = deps.getPrefs();
  const list = sortedBots();
  const dialog = deps.ctx.GetService("Dialog");
  const canConfirm = typeof dialog.ConfirmAsync === "function";
  const botRows = [];
  for (const bot of list) {
    const status = deps.statusOf(bot);
    const [faceAvatar, faceColor] = avatarAndColor(bot);
    const buttons = [
      Sprite.node({ key: "face", avatar: faceAvatar, material: bot.material ?? "solid", color: faceColor, state: "idle", age: 0, size: 30, t: 0, still: true, label: bot.name }),
    ];
    // The panel keeps its two-press remove on 1.13; here the host's own confirmation dialog is clear enough to
    // ask once, and this row is where the user went looking for it.
    if (canConfirm) {
      buttons.push(ui.button({
        text: deps.t("config.remove"),
        variant: "danger",
        onPress: async () => {
          const ok = await dialog.ConfirmAsync({
            title: deps.t("config.remove"),
            body: deps.t("config.remove.description"),
            confirmLabel: deps.t("config.remove"),
            destructive: true,
          });
          if (ok) {
            await deps.removeBot(bot);
          }
        },
      }));
    }
    botRows.push(ui.settingsRow({
      id: bot.id,
      title: bot.name,
      description: deps.t("settings.botLine", {
        status: deps.t("status." + status),
        memories: (bot.memories ?? []).length,
        agent: bot.agentId,
      }),
    }, ui.row({ gap: 6, align: "center" }, buttons)));
  }
  if (botRows.length === 0) {
    botRows.push(ui.settingsRow({ id: "none", title: deps.t("settings.none") }));
  }
  botRows.push(ui.settingsRow({ id: "new", title: deps.t("new.title"), description: deps.t("new.description") }, ui.row({ gap: 6 }, [
    ui.button({
      text: deps.t("new.create"),
      variant: "primary",
      onPress: () => {
        deps.ctx.GetService("Dialog").Open("new");
      },
    }),
  ])));
  const sizeOptions = [];
  for (const id of ["small", "medium", "large"]) {
    sizeOptions.push({ value: id, label: deps.t("settings.size." + id) });
  }
  const materialOptions = [];
  for (const id of Avatar.MATERIALS) {
    materialOptions.push({ value: id, label: deps.t("material." + id) });
  }
  const savedRoot = typeof prefs.botsRoot === "string" ? prefs.botsRoot : "";
  if (rootEditor === null) {
    rootEditor = deps.ctx.CreateEditor(savedRoot);
    rootEditor.Changed.Connect(() => {
      deps.changed.Fire();
    });
  } else if (rootEditor.Text() === "" && savedRoot !== "") {
    rootEditor.SetText(savedRoot);
  }
  const saveRoot = async () => {
    const path = Model.trim(rootEditor.Text());
    if ((await deps.setBotsRoot(path)) && path !== "") {
      rootEditor.SetText(Workspace.trim(path));
    }
  };
  const rootButtons = [
    ui.button({ text: deps.t("workspace.save"), variant: "neutral", onPress: saveRoot }),
  ];
  if (folderPicker()) {
    rootButtons.unshift(ui.button({
      text: deps.t("workspace.browse"),
      variant: "ghost",
      onPress: async () => {
        const path = await deps.pickDirectory();
        if (typeof path === "string" && (await deps.setBotsRoot(path))) {
          rootEditor.SetText(path);
        }
      },
    }));
  }
  return ui.col({ gap: 14, pad: 16 }, [
    ui.settingsList({ title: deps.t("settings.bots") }, botRows),
    ui.settingsList({ title: deps.t("workspace.title") }, [
      ui.settingsRow({ id: "root", title: deps.t("workspace.title"), description: deps.t("workspace.description") }, ui.col({ gap: 8, w: 320 }, [
        ui.field({ key: "botsRoot", editor: rootEditor, w: "full", placeholder: deps.t("workspace.placeholder"), onSubmit: saveRoot }),
        ui.row({ gap: 6, justify: "end" }, rootButtons),
      ])),
    ]),
    ui.settingsList({ title: deps.t("settings.appearance") }, [
      ui.settingsRow({ id: "size", title: deps.t("settings.size"), description: deps.t("settings.size.description") }, ui.select({
        key: "size",
        value: prefs.sidebarSize ?? "medium",
        options: sizeOptions,
        onChange: (event) => {
          deps.setPref("sidebarSize", event.value ?? "medium");
        },
      })),
      ui.settingsRow({ id: "follow", title: deps.t("settings.follow"), description: deps.t("settings.follow.description") }, ui.switch({
        key: "follow",
        checked: prefs.followPointer !== false,
        label: deps.t("settings.follow"),
        onChange: (event) => {
          deps.setPref("followPointer", event.checked === true);
        },
      })),
      ui.settingsRow({ id: "material", title: deps.t("settings.material"), description: deps.t("settings.material.description") }, ui.select({
        key: "material",
        value: prefs.defaultMaterial ?? "solid",
        options: materialOptions,
        onChange: (event) => {
          deps.setPref("defaultMaterial", event.value ?? "solid");
          draft.material = event.value ?? "solid";
        },
      })),
    ]),
    ui.settingsList({ title: deps.t("settings.avatars") }, [
      ui.settingsRow({ id: "gallery", title: deps.t("settings.avatars"), description: deps.t("settings.avatars.description") }, gallery()),
    ]),
  ]);
}

V.new = function (nextDeps) {
  deps = nextDeps;
  Panel.init(deps);
  draft.material = deps.getPrefs().defaultMaterial ?? "solid";
  return {
    sidebar,
    newDialog,
    panel: (view, props) => {
      const bot = deps.selectedBot();
      if (bot == null) {
        return undefined;
      }
      return Panel.render(view, bot, props);
    },
    settings,
  };
};

module.exports = V;
