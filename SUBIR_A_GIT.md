# Subir a un repositorio

## 1. Descomprime y revisa antes de nada

```bash
unzip gerocargo-suite.zip
cd gerocargo
```

Comprueba que no haya secretos. Debe devolver vacío:

```bash
find . -name ".env" -not -name "*.example"
find . \( -name "*.p12" -o -name "*.key" -o -name "*.pfx" \) 
```

## 2. Inicializa el repositorio

```bash
git init
git branch -M main
git add .
git status          # revisa la lista antes de confirmar
git commit -m "Gerocargo Suite: base del sistema multi-agencia"
```

Si `git status` muestra algún `.env` o `.p12`, **detente**: quítalo del índice
con `git rm --cached <archivo>` antes de confirmar. Un secreto en el historial
no se borra con un commit posterior.

## 3. Conecta con GitHub

Crea el repositorio **privado** en GitHub, sin README ni licencia (ya los tienes).

```bash
git remote add origin git@github.com:tu-usuario/gerocargo-suite.git
git push -u origin main
```

Si usas HTTPS en lugar de SSH:

```bash
git remote add origin https://github.com/tu-usuario/gerocargo-suite.git
```

## 4. Crea la rama de trabajo

```bash
git checkout -b develop
git push -u origin develop
```

`main` es producción, `develop` es donde trabajas. Nunca escribas directo en `main`.

## 5. Protege `main`

En GitHub, en Settings → Branches → Add rule para `main`:

- Requerir pull request antes de fusionar
- Requerir que la verificación pase
- Requerir que la rama esté al día
- Bloquear escritura forzada

La verificación de `.github/workflows/ci.yml` incluye la prueba de aislamiento
entre agencias. Con la regla activa, **una fila cruzada entre agencias impide fusionar**.

## 6. Los secretos van en GitHub, no en el código

Settings → Secrets and variables → Actions:

| Nombre | Para qué |
|---|---|
| `DATABASE_URL` | Cadena de conexión de producción |
| `JWT_SECRET` | Generado con `openssl rand -base64 64` |
| `S3_ACCESS_KEY` / `S3_SECRET_KEY` | Almacenamiento de objetos |
| `ANTHROPIC_API_KEY` | Asistente |
| `SSH_HOST` / `SSH_KEY` | Despliegue al servidor |

## Si ya subiste un secreto por error

Rotarlo es obligatorio: borrarlo del historial no basta, porque ya quedó
registrado en los servidores de GitHub y en cualquier copia clonada.

1. Genera credenciales nuevas y revoca las viejas **primero**.
2. Después limpia el historial con `git filter-repo` o la herramienta BFG.
