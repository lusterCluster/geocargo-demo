# Desplegar la consola en Vercel

Guía específica de este repositorio: `github.com/cayoUte/geocargo-demo`, carpeta `frontend/`.

`frontend/` es una app Vite + React 19 + TypeScript + Tailwind 3.4 que monta las pantallas
del proyecto (`LoginScreen`, `QuickReceive`, `WarehouseBoard`) sobre el design system de
`src/styles/tokens.css`.

---

## 0. Antes de empezar

- [ ] Los commits del andamiaje están empujados a GitHub (`git push origin develop`).
- [ ] Cuenta en vercel.com, registrada **con GitHub** (así no hay que conectar nada después).
- [ ] El repo es de una cuenta personal (`cayoUte`), no de una organización. Esto importa: en
      el plan Hobby, Vercel **no despliega repos privados que viven en una organización** de
      GitHub. Repo personal, privado o público, sí funciona.

No necesitas base de datos, ni backend, ni variables de entorno, ni tarjeta.

---

## 1. Importar el repositorio

1. Entra a [vercel.com/new](https://vercel.com/new).
2. Vercel lista los repos a los que tu cuenta de GitHub tiene acceso de escritura. Elige
   **`geocargo-demo`** y pulsa **Import**.
   - Si no aparece: botón **Adjust GitHub App Permissions** y dale acceso a ese repo.
   - El selector de arriba a la izquierda cambia de cuenta u organización de GitHub.

---

## 2. Configurar el proyecto

Esta es la pantalla que decide si el deploy funciona o no.

| Campo | Valor | Nota |
|---|---|---|
| Project Name | `geocargo-consola` | Libre; define la URL `*.vercel.app` |
| Framework Preset | **Vite** | Debería detectarse solo |
| **Root Directory** | **`frontend`** | ⚠️ **El único ajuste manual. Sin esto falla.** |
| Build Command | `npm run build` | Ya viene en `vercel.json` |
| Output Directory | `dist` | Ya viene en `vercel.json` |
| Install Command | (por defecto) | Usará `npm ci` con el `package-lock.json` |
| Environment Variables | **ninguna** | Vacío = modo demostración |

Para el Root Directory: pulsa **Edit** junto al campo, navega y elige la carpeta `frontend`.
Es lo que le dice a Vercel dónde está el `package.json`; la raíz del repo no tiene ninguno
porque es un monorepo con backend, base de datos y apps móviles.

Pulsa **Deploy**. Tarda entre 40 y 90 segundos.

---

## 3. Verificar que quedó bien

Abre la URL que te da Vercel y comprueba, en orden:

1. Carga la pantalla de login con la franja ocre de **Demostración** arriba.
2. Entra con cualquier correo que tenga `@` y cualquier contraseña.
3. En **Ingreso rápido**, escanea estos tres códigos y presiona Enter en cada uno:

   | Escribe | Debe pasar |
   |---|---|
   | `1Z99A5689962` | Sello verde **Asignado**, con casillero `GCG-1042` |
   | `1Z99A5689901` | Sello ocre **Duplicado** |
   | cualquier cosa de 6+ caracteres | Sello rojo **Sin dueño** + 3 candidatos |

4. Los contadores de la derecha (Recibidos hoy, Sin asignar) se mueven con cada escaneo.
5. Ve a **Tablero de bodega** y filtra por agencia (`Azucouriers` deja 3 filas).
6. **Recarga la página estando en `/panel`.** Debe seguir funcionando: si sale 404, el
   rewrite de SPA de `vercel.json` no se aplicó.

Las tipografías Archivo e IBM Plex se cargan desde Google Fonts. Si se ven genéricas, es la
red, no el build.

---

## 4. Rama de producción: `develop` vs `main`

Vercel elige la rama de producción así: usa `main` si existe, luego `master`, luego la rama
por defecto del repo. Tu trabajo está en **`develop`**, y `main` va atrás.

Consecuencia: **los previews de `develop` funcionan, pero la URL de producción servirá `main`,
que todavía no tiene el frontend.** Dos salidas:

**A. Apuntar producción a `develop`** (más rápido para una demo)

Project Settings → **Environments** → **Production** → **Branch Tracking** → escribe
`develop` → **Save**. El siguiente push a `develop` genera deploy de producción.

**B. Llevar el trabajo a `main`** (lo correcto si `main` es tu rama estable)

```bash
git checkout main
git merge develop
git push origin main
```

En cualquier caso, cada push a una rama que no sea la de producción genera su propia URL de
preview. Eso ya funciona sin configurar nada.

---

## 5. Cuando exista el backend

Mientras no exista `VITE_API_URL`, `src/lib/api.ts` no toca la red: resuelve todo contra
`src/lib/mock.ts`. Definir esa variable **apaga los mocks por completo** y cada petición sale
al backend real, con `x-tenant`, refresco de token y `credentials: include`.

Project Settings → **Environment Variables**:

| Variable | Ejemplo | Para qué |
|---|---|---|
| `VITE_API_URL` | `https://api.tu-dominio.com/api/v1` | Apaga los mocks |
| `VITE_TENANT_CODE` | `GCG` | Agencia, si el subdominio no la resuelve |
| `VITE_WAREHOUSE_ID` | `1` | Bodega que atiende esta consola |

Dos trampas conocidas:

- **Vite inyecta estas variables en tiempo de build, no de ejecución.** Después de
  cambiarlas hay que **Redeploy**; guardar no basta.
- El backend tiene que permitir el origen de Vercel por **CORS con credenciales**
  (`Access-Control-Allow-Credentials: true` y el origen explícito, nunca `*`), porque el
  refresco de sesión viaja en cookie `httpOnly`.

---

## 6. Si algo falla

| Síntoma | Causa casi siempre | Arreglo |
|---|---|---|
| `No package.json found` / `Could not detect framework` | Root Directory quedó en la raíz | Settings → General → Root Directory = `frontend` → Redeploy |
| Build falla en `tsc --noEmit` | Error de tipos real | Reprodúcelo local: `cd frontend && npm run build` |
| Página en blanco, consola con 404 de `/assets/...` | Output Directory equivocado | Debe ser `dist` |
| 404 al recargar en `/panel` | Falta el rewrite de SPA | Confirma que `frontend/vercel.json` está commiteado |
| La URL de producción no tiene el frontend | Producción apunta a `main` | Ver la sección 4 |
| Cambié una variable y no pasó nada | Vite compila las variables | Redeploy |
| `Cannot deploy private repository` | Hobby + repo en una organización | Hazlo público o pasa a Pro |
| El login rechaza mi correo | El mock exige un `@` | Usa `demo@gerocargo.com` |

Los logs completos están en el deploy → pestaña **Building**. El error real casi siempre está
en las últimas 20 líneas.

---

## 7. Alternativa: desde tu terminal, sin GitHub

```bash
npm i -g vercel
cd frontend
vercel          # preview; pregunta y crea el proyecto
vercel --prod   # producción
```

Al preguntar por el directorio, estando ya dentro de `frontend/` responde `.`.

---

## 8. Trabajo local

```bash
cd frontend
npm install
npm run dev        # http://localhost:5173, modo demostración
npm run build      # typecheck + build de producción en dist/
npm run preview    # sirve dist/ para revisar el build
```

---

## Lo que este despliegue no cubre

El `backend/` (NestJS + Prisma + SQL Server + colas) **no corre en Vercel** tal como está: es
un servidor con estado, con un worker aparte y una base relacional. Va en un host de
contenedores siguiendo `infra/docker-compose.yml` — Railway, Render, Fly.io o una VPS con
Docker. Vercel aquí sirve solo la capa web.

Las apps Flutter de `mobile/` tampoco: van a Play Store y App Store, ver `05_APPS_MOVILES.md`.
