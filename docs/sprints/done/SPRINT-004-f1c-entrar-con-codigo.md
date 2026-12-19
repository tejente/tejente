---
id: SPRINT-004
title: F1c Entrar con un código de seis cifras enviado por correo
slug: f1c-entrar-con-codigo
status: done
priority: 25
created_at: 2026-12-17
depends_on: [SPRINT-003]
base_branch: dev
target_branch: dev
executor_model: sonnet
auto_merge: true
max_fix_rounds: 2
estimated_size: M
tags: [redesign, accounts, mail, security]
---

# SPRINT-004 — F1c Entrar con un código de seis cifras enviado por correo

## Objetivo

Una persona con cuenta entra desde la pantalla de acceso escribiendo su correo y un código de seis cifras que recibe por correo (caduca en 10 minutos, un uso, cinco intentos), sin necesidad de recordar su contraseña; sin correo configurado, esta puerta no existe.

## Contexto

Segunda mitad del pendiente de F1 (umbral 7.3 del plan marco). Depende de SPRINT-003, que añade la infraestructura de correo de acceso (tokens, límites, rutas ocultas sin correo).

- Diseño: `design/artifact/Acceso.dc.html` («Enviarme un código», «Te hemos enviado un código. Caduca en 10 minutos», «Código de 6 cifras», «Enviar otro código»).
- Patrón a reutilizar: el PIN de OAuth, `Accounts.OAuth.Pin` (6 dígitos aleatorios, PBKDF2 con sal, 10 min, 5 intentos, un uso), `RequestPin` y `VerifyPin` (respuesta idéntica para cuenta, no miembro o fuera de límite; cada intento consume uno antes de mirar el PIN). No se debe copiar lógica: extraer lo común o reutilizarlo.
- Correo: `TejenteWeb.Mail` y ML1/ML2 (tras el commit, nunca un secreto en eventos ni logs).
- Sesiones y temporales: `LogIn` devuelve `{:password_change_required, token}` para una contraseña temporal (AUTH12); `LoginPolicy` limita intentos (AUTH18).
- Reglas del repo: `tejente/CLAUDE.md`.

## Alcance

### Dentro

- Con correo configurado, la pantalla de acceso ofrece «Enviarme un código» con el correo, y una pantalla para escribir el código de seis cifras con «Enviar otro código».
- Casos de uso en `accounts` para pedir y verificar el código de acceso: respuesta idéntica para correo con cuenta, sin cuenta o fuera de límite (3 por correo y hora, 10 por IP y hora); el código no se guarda en claro; cada intento consume uno de cinco antes de mirar el código; caduca a los 10 minutos; un solo uso.
- Verificar el código correcto abre una sesión normal (con su navegador registrado como las demás).
- Si la cuenta aún tiene contraseña temporal vigente, el código entra por la sesión restringida de cambio de contraseña (AUTH12), de modo que la persona tiene que elegir una contraseña y la temporal deja de valer.
- Evento `accounts.user.code_login.v1` (o el nombre que fije el plan) solo con ids y payload congelado; nunca el código.
- Respeta y comparte la limitación de intentos de acceso (AUTH18).
- Sin correo configurado, las rutas del código responden 404 y no se muestra ningún botón.
- Requisitos en `docs/SPEC.md`, nota en `docs/CONTEXT_MAP.md`, plan en `docs/plans/2026-12-17-redesign-f1c-code-login.md`.

### Fuera

- Recuperar contraseña con enlace (SPRINT-003).
- Códigos para las conexiones OAuth (ya existen, OA2).
- Aviso por correo de «nuevo acceso» o detección de dispositivo.
- Configurar Resend en producción.

## Plan de implementación

1. Plan en `docs/plans/` y requisitos en SPEC como pendientes; sin código.
2. Tests primero (verlos fallar): casos de uso en `accounts` (pedir, verificar, límites, caducidad, intentos, un uso, respuesta idéntica, cuenta con temporal); web (404 sin correo, flujo completo, correo enviado tras el commit, código ausente de logs y eventos).
3. Extraer o reutilizar `Accounts.OAuth.Pin` en un módulo común si hace falta, sin cambiar el comportamiento del PIN de OAuth (sus tests siguen en verde).
4. Migración expand-only para guardar el código de acceso; `mix ddd.check_migrations --lock` tras revisarla.
5. Casos de uso `RequestLoginCode` y `VerifyLoginCode`; evento y fixture congelado.
6. Pantallas (pedir, escribir el código, reenviar) y correo; estilo Cajetin.
7. Revisión en navegador con base temporal y `Mail.Console`; escritorio y 375 px.
8. SPEC, CONTEXT_MAP, estado del plan; `scripts/verify.sh`.

## Decisiones ya tomadas

- Seis cifras, 10 minutos, 5 intentos, un uso, 3 por correo y hora, 10 por IP y hora (los de OAuth).
- Cuenta con contraseña temporal: entra por el código y elige contraseña; la temporal deja de valer (decidido por el usuario el 2026-12-17).
- Sin correo configurado no se muestra nada de correo y las rutas responden 404 (decidido el 2026-12-17).
- La respuesta es idéntica sin cuenta, sin membresía o fuera de límite.
- Código, nombres y docs en inglés; textos de interfaz en español.

## Preguntas abiertas

- (ninguna)

## Criterios de aceptación

- [ ] Pedir código para un correo con cuenta y para uno sin cuenta devuelve la misma respuesta — test.
- [ ] El código correcto abre una sesión normal; uno incorrecto, caducado, usado o con los cinco intentos gastados da el mismo error — tests.
- [ ] El sexto intento con el código correcto también falla — test.
- [ ] El código no aparece en logs, eventos ni base de datos en claro — test.
- [ ] Una cuenta con contraseña temporal vigente que entra por código acaba en la pantalla de elegir contraseña y la temporal deja de valer — test.
- [ ] Sin correo configurado, las rutas responden 404 y no hay botón en el acceso — test.
- [ ] Los tests del PIN de OAuth siguen en verde sin cambios de comportamiento.
- [ ] `scripts/verify.sh` termina con «verify: all green».

## Verificación

```bash
cd tejente
mix format --check-formatted
MIX_ENV=test mix ddd.check_migrations
scripts/verify.sh
```

- Probar a mano en dev con `Mail.Console` (el código sale en el log): pedir, introducir, entrar; equivocarse cinco veces; probar con una cuenta con contraseña temporal.
- Resultado esperado: tras cinco fallos hay que pedir otro código; la cuenta temporal acaba en la pantalla de elegir contraseña.

## Riesgos y límites

- Qué podría romperse: el PIN de OAuth si se extrae código común, y el control de intentos de acceso.
- Seguridad: seis cifras solo son seguras con límite de intentos, caducidad y un uso; no relajar ninguno.
- Producción: el correo puede no estar configurado; entonces la función no se ve.
- No tocar: restablecer por admin, invitaciones, recuperación por enlace (SPRINT-003).
- Migraciones: sí, expand-only; se revierte descartando la tabla o columna nueva.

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
- Inicio: 2026-12-17T06:22:13+01:00
- Rama: sprint/sprint-004-f1c-entrar-con-codigo
- PR: PR 26
- Fin: 2026-12-17T06:38:44+01:00
