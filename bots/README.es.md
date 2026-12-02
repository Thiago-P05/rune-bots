<div align="center">

# Bots para OpenCode Rune

**Compañeros persistentes para OpenCode Rune: cara, un chat continuo, memoria invisible, rutinas y avatares animados.**

[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![OpenCode Rune](https://img.shields.io/badge/OpenCode%20Rune-1.13%2B-6f42c1)](https://github.com/anomalyco/opencode-rune)
[![Platform](https://img.shields.io/badge/platform-Windows-2ea44f)](#compatibilidad)

[English](README.md) · [Instalación](#instalación) · [Memoria](#cómo-funciona-la-memoria) · [Privacidad](#privacidad)

</div>

![Rune Bots](docs/images/hero.svg)

Bots convierte agentes de OpenCode en compañeros persistentes. Cada bot sigue siendo un agente de OpenCode, con su
sesión, sus skills y sus permisos; el plugin le da nombre, avatar animado, un chat continuo, un sitio en el sidebar,
memoria y rutinas programadas.

## Qué incluye

- **Un chat continuo por bot**, conservado entre reinicios y abierto desde el sidebar.
- **Memoria invisible:** el bot aprende de ti y escribe un comentario HTML que el chat nunca muestra.
- **Panel nativo** de comportamiento, memoria, equipo y rutinas.
- **Rutinas** como Automations de OpenCode, con *Run now* y una marca oculta que impide que sus turnos enseñen memoria.
- **23 avatares animados** con seis estados y cinco materiales.
- **Un bot principal** que puede leer y cambiar a los demás con las tools `bots_*`; los bots pueden hablar entre ellos
  con `bots_ask`.

![El sidebar](docs/images/sidebar.svg)

## Instalación

1. Copia `bots/` a tu carpeta de plugins de Rune, **o** arranca Rune con `--plugin-dir` apuntando a la carpeta que lo
   contiene. Nunca las dos cosas.
2. Reinicia Rune. Requisitos: **Windows**, **OpenCode Rune 1.13+**, layout **Side tabs** y `"automations": true` para
   las rutinas.
3. Abre **Settings › Bots**, crea un bot o adopta un agente existente, y elige un bot principal.

![Panel de ajustes](docs/images/panel.svg)

## Cómo funciona la memoria

![Memoria invisible](docs/images/memory.svg)

El bot escribe un comentario HTML oculto al final de su respuesta:

```
<!-- remember color: green -->
```

El renderizador de Rune no lo dibuja, así que el chat solo muestra la respuesta. Reutilizar un tema (`color`,
`language`, `editor`) sustituye el hecho anterior y archiva la redacción vieja. La memoria vive como Markdown plano en
la carpeta del bot (`MEMORY.md`, `topics/<tema>.md`, `archive.md`). Solo tus mensajes enseñan: las respuestas a otro bot
(`[Message from bot …]`) y los turnos de rutina (`[Routine: …]`) se ignoran.

## Rutinas

![Rutinas](docs/images/routines.svg)

Son Automations de OpenCode creadas desde el panel: diaria, días laborables, semanal, cada N horas, una vez o cron.
Cada una envía un prompt al chat del bot según el horario, con **Run now** para probarla. El prompt guardado lleva una
marca `[Routine: …]` que el editor oculta y que impide que ese turno enseñe memoria.

## Avatares

![Avatares](docs/images/avatars.svg)

**Open Bot Avatar v0.5.2** (MIT) renderizado de forma nativa: gato, fantasma, libro, cerebro, cohete, estrella, nube,
escudo, conejo, cámara, paleta, sombrero de bruja, mando, mancuerna, taza, bombilla, chat, brote, regadera, toro, huevo,
lupa y pincel. Cada uno con idle, pensando, trabajando, esperando, bloqueado y terminado; la animación se pausa cuando la
ventana pierde el foco.

## Compatibilidad

- **OpenCode Rune 1.13+**, contrato `1.13`; las APIs nuevas se usan tras `ctx.contract` con fallback.
- **Solo Windows** por las escrituras con PowerShell; el manifiesto lo declara.
- Las rutinas dependen de la API experimental de Automations.

## Privacidad

La memoria es Markdown plano en tu disco. El bot guarda lo que aprende como comentarios HTML ocultos en sus respuestas;
el chat no los muestra, pero el comentario queda en el transcript de la sesión. Solo aprende de tus mensajes, nunca de
otros bots, rutinas, salidas de tools ni páginas web. Las memorias (también las que añades tú) van en el prompt que se
envía al proveedor del modelo. No guardes contraseñas, claves ni otros secretos como memorias.

## Licencia

MIT. Ver [`LICENSE`](LICENSE) y [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md). Los avatares son Open Bot Avatar
v0.5.2 de Dominik Scholz (MIT); los prompts base vienen de OpenCode (MIT).
