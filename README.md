# Sepehr Panel

## Shared Windows server (recommended)

For one Sepehr Panel installation shared by every Windows account and every team member, sign in once with the server's administrator account and run:

```powershell
git pull --ff-only origin main
.\Install-Sepehr-Panel-Server.bat
```

This is the only setup action that requires administrator permission. It configures the Hyper-V VM, deploys the application, registers a machine-startup task running as Windows `SYSTEM`, enables the VM and application to start after a reboot, creates the local/LAN port forwarding and firewall rule, and adds a shared desktop and sign-in shortcut.

After installation:

- every Windows user opens `Open-Sepehr-Panel.bat`, the shared **Sepehr Panel** desktop shortcut, or simply signs in and waits for the browser to open;
- ordinary users are not prompted for an administrator password, Docker, SSH, Hyper-V, or database configuration;
- local users open `http://localhost:3000`, while LAN users open `http://SERVER-COMPUTER-NAME:3000`;
- all application accounts use the same API and MySQL database while preserving their own roles, ownership, and activity history;
- signing out does not stop the server, and restarting or shutting down Windows does not delete database data;
- the database remains in the persistent VM disk and Docker volume. Never delete the VM disk or run `docker compose down -v` unless permanent data deletion is intended.

`Start-Sepehr-Portable.bat`, the VM builder, repair scripts, and deployment scripts are administrator/setup tools. Team members should not run them. If a normal user runs the older `Start-Sepehr-Panel.bat` after machine installation, it automatically routes to the non-administrative website launcher.

## Standalone Docker startup

Windows users can double-click `Start-Sepehr-Panel.bat` in the project folder. The launcher:

- automatically starts the complete portable Hyper-V server when `Sepehr-Panel-Server` is installed, otherwise uses Docker;
- automatically deploys or repairs Sepehr Panel inside a newly built portable VM and updates it when the Git version changes;
- starts Docker Desktop when necessary;
- creates a private `.env` configuration on the first run without overwriting an existing one;
- automatically selects and remembers a free web port when the configured port is occupied;
- checks GitHub for updates when Git is available;
- treats image-update errors as non-blocking and starts locally cached images immediately;
- pulls and starts MySQL, the backend API, and the web application;
- builds the complete stack locally when published images are temporarily unavailable and no cached copy exists;
- waits for the services to become ready; and
- opens `http://localhost:WEB_PORT` in Google Chrome, or the default browser when Chrome is unavailable.

Use `Start-Sepehr-Panel.bat --docker` to explicitly use Docker on a computer that also contains the portable VM.

Docker Desktop must be installed once on the computer. Normal launches and `docker compose down` preserve the local MySQL data. Never use `docker compose down -v` unless the database should be permanently removed.

### Use one standalone Docker installation with the whole team

Install and start Sepehr Panel on **one always-on Windows computer**. Other users do not need to clone the repository or run Docker. They open:

```text
http://SERVER-IP:WEB_PORT
```

For example, if the server address is `192.168.1.20` and `WEB_PORT=3000`, users open `http://192.168.1.20:3000`. Allow the selected web port through Windows Firewall and reserve the server address in the router/DHCP server so it does not change. All users then share the same API and persistent MySQL database while retaining their own accounts, roles, ownership, and activity history.

`Start-Sepehr-Panel.bat --docker` is the standalone Docker launcher. Run it on the server computer; it pulls published images, preserves its private `.env`, preserves the database volume, and opens the local site. Do not copy `.env` or database snapshots into Git.

### Portable Hyper-V VM

The `ops` folder also contains the portable Hyper-V staging workflow used for this installation. During administrator setup, `Start-Sepehr-Portable.bat` starts `Sepehr-Panel-Server`, discovers its current address, waits for both the API and website, and opens the site. If the imported VM cannot obtain an IPv4 address, the launcher offers a guarded `REPAIR` operation after 90 seconds. That operation updates only the VM's cloud-init configuration disk, gives the VM a private static address behind Windows NAT, enables team access through `http://SERVER-COMPUTER-NAME:3000`, and leaves the Ubuntu/application disk and physical drives unchanged.

The builder and deployment scripts are administrative/setup tools, not daily launchers. The complete VM can later be exported from Hyper-V and imported on the final server; its virtual disk includes the persistent MySQL volume. After import, connect its network adapter to the server's external Hyper-V switch and assign or reserve a stable LAN address.

Sepehr Panel is one portable repository containing:

- Next.js 16 frontend
- ASP.NET Core 8 REST API
- MySQL 8 database
- Docker Compose configuration for all three services

The inventory workspace includes an equipment overview dashboard, table and grid catalog views, asset tags and serial numbers, categories, team assignment, locations, lifecycle status and condition, supplier and purchasing details, warranty alerts, stock adjustments, and a per-user activity history.

The active issue board persists data through the API. Local browser storage is retained only as an offline fallback.

## First-time setup

Requirements for development are Node.js 20+, .NET SDK 8, Docker Desktop, and Git.

Create your private environment file:

```powershell
Copy-Item .env.example .env
```

Edit `.env` and replace every password and the JWT key.

Install frontend and backend dependencies:

```powershell
npm ci
dotnet restore backend/SepehrPanel.Api/SepehrPanel.Api.csproj
```

## Database migrations

The required migration files are already committed. Docker automatically applies pending migrations when the API starts, so a normal installation on another system does not require the .NET SDK or a manual EF command.

Only after a future backend model change requires a new migration, run these commands from the repository root:

```powershell
dotnet tool restore
docker compose up -d mysql
dotnet tool run dotnet-ef migrations add YourMigrationName --project backend/SepehrPanel.Api/SepehrPanel.Api.csproj --startup-project backend/SepehrPanel.Api/SepehrPanel.Api.csproj --output-dir Data/Migrations
dotnet tool run dotnet-ef database update --project backend/SepehrPanel.Api/SepehrPanel.Api.csproj --startup-project backend/SepehrPanel.Api/SepehrPanel.Api.csproj
```

The repository pins EF Core CLI 8 locally, so no global EF installation is required. After the migration exists, the Docker API automatically applies pending migrations whenever it starts. This makes subsequent installations on other systems automatic.

## Run everything with Docker

```powershell
docker compose up -d --build
docker compose ps
```

Open:

- Application: `http://localhost:3000`
- API: `http://localhost:5000`
- MySQL: `localhost:3306`

Stop the application without deleting data:

```powershell
docker compose down
```

To intentionally remove the local database volume too:

```powershell
docker compose down -v
```

The initial accounts are seeded at startup. Their passwords come from `.env`:

- `admin` / `SEED_ADMIN_PASSWORD`
- `sepehr.one` / `SEED_USER_ONE_PASSWORD`
- `sepehr.two` / `SEED_USER_TWO_PASSWORD`
- the fourteen named team accounts / `SEED_TEAM_PASSWORD`

Change all initial passwords before a public deployment. Team members can change their own username and password from their profile; those changes are stored in the shared database. The inventory seed data includes one record created by each standard user so attribution is immediately visible after login.

## Run without Docker

Start MySQL first, then run these in separate terminals:

```powershell
dotnet run --project backend/SepehrPanel.Api/SepehrPanel.Api.csproj
```

```powershell
npm run dev
```

Swagger is available in Development at `http://localhost:5000/swagger`.

## Verify before publishing

```powershell
npm run typecheck
npm test
npm run build
dotnet build backend/SepehrPanel.Api/SepehrPanel.Api.csproj
docker compose config --quiet
```

## Upload to GitHub

Create an empty repository on GitHub without a generated README or `.gitignore`. Then run:

```powershell
git add .
git commit -m "Set up Sepehr Panel frontend API and MySQL"
git branch -M main
git remote add origin https://github.com/YOUR_USERNAME/sepehr-panel.git
git push -u origin main
```

If `origin` already exists, replace the remote command with:

```powershell
git remote set-url origin https://github.com/YOUR_USERNAME/sepehr-panel.git
```

Never commit `.env`; only `.env.example` should be shared.

## Run from GitHub on another system

```powershell
git clone https://github.com/YOUR_USERNAME/sepehr-panel.git
Set-Location sepehr-panel
Copy-Item .env.example .env
```

Set strong secrets in `.env`, then run:

```powershell
docker compose up -d --build
```

Because the committed migration is applied automatically by the API, no .NET or Node installation is needed on the second system; it only needs Git and Docker Desktop.

## Publish images to Docker Hub

Set `DOCKERHUB_REPOSITORY`, `API_IMAGE_TAG`, and `WEB_IMAGE_TAG` in `.env`, then:

```powershell
docker login
docker compose build
docker compose push api web
```

This publishes:

- `farzanehmajd/sepehr-panel:api-latest`
- `farzanehmajd/sepehr-panel:web-latest`

On another system, copy `docker-compose.yml` and `.env` (or clone the Git repository), then run without rebuilding:

```powershell
docker compose pull api web
docker compose up -d --no-build
```

MySQL data is stored in the named Docker volume `sepehr_mysql`. Docker images do not contain your database records; use `mysqldump` and restore when moving existing production data.

### Restore a private database snapshot

Keep database snapshots outside public Git repositories and container images. After copying a trusted `sepehr-panel-*.zip` snapshot into the project on the destination computer, extract it and restore the SQL file before starting the API:

```powershell
docker compose up -d mysql
docker compose exec -T mysql sh -lc 'until mysqladmin ping -h localhost -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" --silent; do sleep 2; done'
$snapshot = Get-ChildItem .\backups\sepehr-panel-*.zip | Sort-Object LastWriteTime -Descending | Select-Object -First 1
Expand-Archive $snapshot.FullName -DestinationPath .\backups\restore -Force
$sql = Get-ChildItem .\backups\restore\*.sql | Select-Object -First 1
$mysqlContainer = docker compose ps -q mysql
docker cp $sql.FullName "${mysqlContainer}:/tmp/sepehr-panel-backup.sql"
docker compose exec -T mysql sh -lc 'mysql -u"$MYSQL_USER" -p"$MYSQL_PASSWORD" "$MYSQL_DATABASE" < /tmp/sepehr-panel-backup.sql'
docker compose up -d
```

Use `docker compose ps -q mysql` if the MySQL container has a different generated name. Treat snapshots as secrets: they contain account records and password hashes.

## Production notes

- Put the web service behind HTTPS using a reverse proxy or managed hosting platform.
- Use long random values for `JWT_KEY`, database passwords, and the initial administrator password.
- Set `Demo__AllowAnonymousIssues=false` for a private production board.
- Restrict or remove the public MySQL `3306` port when deploying to a server.
- Back up MySQL regularly.
- Review `npm audit` before public deployment; the dormant XLSX/export dependency currently reports an upstream security advisory.

## API endpoints

- `GET /health`
- `POST /api/login`
- `POST /api/refresh`
- `GET/POST/PUT/DELETE /api/issues`
- `/api/project`
- `/api/task`
- `/api/board`
- `/api/card`
- `/api/inventory`
- `/api/time-entry`
- `/api/user`

Successful API payloads use the existing frontend format: `{ "result": ... }`.
