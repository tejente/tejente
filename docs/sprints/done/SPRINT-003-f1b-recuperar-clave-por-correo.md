---
id: SPRINT-003
title: F1b Recuperar la contraseña por correo con un enlace
slug: f1b-recuperar-clave-por-correo
status: done
priority: 30
created_at: 2026-12-17
depends_on: []
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [redesign, accounts, mail, security]
---

# SPRINT-003 — F1b Recuperar la contraseña por correo con un enlace

## Objetivo

Quien ha olvidado su contraseña la recupera desde la pantalla de acceso con un enlace que recibe por correo (caduca en una hora, un solo uso), sin depender de un admin; si no hay correo configurado, la pantalla sigue diciendo «Pide a quien administra la red que te la restablezca».

## Contexto

Pendiente que F1 («cuentas sin correo», ya en `dev`) dejó fuera: umbral 7.3 del plan marco, «Sign-in by e-mail code and password recovery by e-mail».

- Diseño: `design/artifact/Acceso.dc.html` (estados «Nueva contraseña», «Te enviamos un enlace para elegir otra. Caduca en una hora», «Si el correo tiene cuenta, el enlace ya va de camino»).
- Correo: `TejenteWeb.Mail` (`deliver/1`, `enabled?/0`, adaptadores Resend, None, Console en dev); requisitos ML1 y ML2 en `docs/SPEC.md` (se envía tras confirmar el caso de uso, nunca dentro de una transacción, nunca un token en eventos ni logs).
- Patrón a reutilizar: respuesta idéntica exista o no la cuenta y límite de peticiones, como `Accounts.OAuth.RequestPin` (OA2/OA3: 3 por dirección y hora, 10 por IP y hora); tokens como `session_tokens` con contexto propio (como `password_change`) y solo su hash guardado.
- Cambio de contraseña ya existente: `ChangePassword` / `ChangeTemporaryPassword` (AUTH12, AUTH16), que cierra las demás sesiones.
- Reglas del repo: `tejente/CLAUDE.md` (hexagonal, `boundary`, TDD, migraciones expand-only, eventos con solo ids, `scripts/verify.sh`).
- Decisión previa: las cuentas siguen sin registro abierto (AUTH11); esto no crea cuentas.

## Alcance

### Dentro

- Con correo configurado, la pantalla de acceso ofrece «¿La has olvidado?» que lleva a pedir el enlace con el correo.
- Caso de uso en `accounts` que, para un correo con cuenta, crea un token de recuperación (contexto propio, 1 hora, un solo uso, solo su hash guardado) y devuelve lo necesario para enviarlo; para un correo sin cuenta o pedido fuera de límite devuelve exactamente la misma respuesta sin envío.
- El web envía el correo después de confirmar el caso de uso, con el enlace; sin correo configurado las rutas responden 404 y la pantalla muestra el texto actual de pedir al admin.
- Página del enlace: elegir nueva contraseña (12–72 bytes, no puede ser la temporal vigente), que consume el token, cierra todas las sesiones de esa persona e inicia sesión normal; un enlace caducado, usado o inventado muestra el mismo mensaje.
- Evento `accounts.user.password_recovered.v1` solo con ids, con payload congelado; nunca el token.
- Respeta la limitación de intentos de acceso de AUTH18 (no abre una vía para sortearla).
- Requisitos nuevos en `docs/SPEC.md`, nota en `docs/CONTEXT_MAP.md`, plan en `docs/plans/2026-12-17-redesign-f1b-password-recovery.md`.

### Fuera

- Entrar con código de seis cifras (SPRINT-004).
- Aviso por correo tras cambiar la contraseña, y las preferencias «Avisos por correo».
- Configurar Resend, remitente o dominio en producción.
- Restablecer por un admin (ya existe, AUTH15).

## Plan de implementación

1. Plan en `docs/plans/` y requisitos en SPEC como pendientes; sin código.
2. Tests primero (verlos fallar): dominio y casos de uso en `accounts` — crear token, respuesta idéntica con y sin cuenta, límites por correo e IP, caducidad, un solo uso, cierre de sesiones; web — rutas 404 sin correo, correo enviado tras el commit y sin token en log ni evento.
3. Migración si hace falta (expand-only) para el token y el contador de peticiones; `mix ddd.check_migrations --lock` tras revisarla.
4. Caso de uso `RequestPasswordRecovery` y `RecoverPassword`; evento y fixture congelado.
5. Pantallas: pedir el enlace, correo (texto y HTML), página de nueva contraseña; estilo Cajetin.
6. Revisión en navegador con base temporal y adaptador `Mail.Console` en dev; escritorio y 375 px.
7. SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- Enlace de una hora, un solo uso; no código.
- La respuesta es idéntica para un correo con cuenta, sin cuenta o sobre el límite; nada permite saber quién tiene cuenta.
- Sin correo configurado no se muestra nada de correo: igual que hoy, y las rutas responden 404.
- Recuperar cierra todas las sesiones de la persona.
- Los agentes (claves y OAuth) no se desconectan; si hay sospecha, un admin usa «Restablecer» con la casilla de agentes (AUTH15).
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Pedir recuperación para un correo con cuenta y para uno sin cuenta devuelve la misma respuesta HTTP y el mismo texto — test.
- [ ] Solo se envía correo al correo con cuenta y el token no aparece en eventos, logs ni en la base de datos en claro — test.
- [ ] A la cuarta petición por correo en una hora, o la undécima por IP, no se envía nada y la respuesta sigue siendo la misma — test.
- [ ] El enlace caduca a la hora, solo se usa una vez y uno inventado o usado da el mismo mensaje — tests.
- [ ] Recuperar cierra todas las sesiones de la persona y entra con una nueva; la contraseña antigua deja de valer — test.
- [ ] Sin correo configurado, las rutas de recuperación responden 404 y la pantalla de acceso mantiene el texto actual — test.
- [ ] El evento `accounts.user.password_recovered.v1` tiene payload congelado y solo ids — `mix ddd.check_migrations` y test.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar a mano en dev con `Mail.Console` (el enlace sale en el log): pedir, abrir, elegir contraseña, volver a entrar; abrir el enlace por segunda vez.
- Resultado esperado: el segundo uso muestra el mensaje de enlace no válido.

## Riesgos y límites

- Qué podría romperse: la pantalla de acceso y su control de intentos (AUTH18).
- Riesgo de producción: el correo puede no estar configurado en producción; en ese caso la función queda oculta y no hay efecto. Configurar Resend no es de este sprint.
- No tocar: invitaciones, restablecer por admin, OAuth PIN.
- Migraciones: sí si hace falta almacenar el token/contador; expand-only; se revierte descartando la tabla o columna nueva, que nada antiguo lee.

## Registro de ejecución

> Esta sección la rellena el orquestador, no quien escribe el sprint.

- Inicio:
- Rama:
- Worktree:
- Agente ejecutor:
- PR:
- CI:
- Revisión:
- Merge (commit):
- Fin:
- Notas / bloqueos:
- Inicio: 2026-12-17T05:56:50+01:00
- Rama: sprint/sprint-003-f1b-recuperar-clave-por-correo
- PR: PR 25
- Fin: 2026-12-17T06:11:46+01:00
