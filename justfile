# Vritti infrastructure — task runner (install: `brew install just`).
# Bare `just` lists every recipe. Every recipe wraps `infisical run` so tofu + ansible get their secrets.
#
# tofu recipes take a FOLDER arg — a dir under tofu/, each with its own state:
#   network/excloud    → Excloud reserved IPs + the shared vritti-core security group
#   network/aws        → AWS Elastic IPs + the vritti-cloud / vritti-core security groups + SSH key pair
#   network/cloudflare → DNS, zone settings, zero-trust tunnels + Access (points DNS at a provider's IPs)
#   cloud/excloud      → the cloud control-plane VM on Excloud        cloud/aws → the same VM on AWS
#   apw1/excloud       → the apw1 core/agent VM on Excloud            apw1/aws  → the same VM on AWS
# Role folder first, provider inside it. The TOP-level folder name (apw1, …) is also the Ansible core env.
# ansible recipes take an ENV arg — the deployment (apw1, apw2, …, or `dev`).
# Omit the arg on any recipe to get an interactive picker menu.

_default:
    @just --list

# Point the admin-SSH allow-list at this machine's current public IP and apply it (core + cloud SGs)
ip-update:
    #!/usr/bin/env bash
    set -euo pipefail
    ip=$(curl -fsS https://api.ipify.org)
    [ -n "$ip" ] || { echo "could not detect public IP" >&2; exit 1; }
    echo "Current public IP: $ip"
    read -r -p "Set admin SSH allow-list to ${ip}/32 and apply (network/excloud + network/aws + cloud/excloud)? [y/N] " ok
    [ "$ok" = y ] || [ "$ok" = Y ] || { echo "aborted (no changes)"; exit 0; }
    for r in network/excloud network/aws cloud/excloud; do
      printf 'ssh_allowed_cidr = "%s/32"\n' "$ip" > "tofu/$r/admin.auto.tfvars"
    done
    for r in network/excloud network/aws cloud/excloud; do
      # -auto-approve must only ever UPDATE the SSH rule. A layer that was never applied (no managed
      # resources in state) would instead CREATE all its infra (e.g. AWS Elastic IPs → billing), so skip it.
      # Captured into a variable, not piped into `grep -q` (an early grep exit SIGPIPEs tofu, which
      # pipefail reads as "empty"); </dev/null so infisical/tofu can never grab the terminal mid-loop;
      # data sources (data.* / module.x.data.*) don't count as applied.
      managed=$(cd "tofu/$r" && infisical run --silent -- tofu state list </dev/null 2>/dev/null | grep -vcE '(^|\.)data\.' || true)
      if [ "${managed:-0}" -eq 0 ]; then
        echo "── skipping $r (not applied yet — run 'just tf-apply $r' deliberately first) ──"
        continue
      fi
      echo "── applying $r ──"
      (cd "tofu/$r" && infisical run -- tofu apply -auto-approve)
    done
    echo "✓ admin SSH now allowed from ${ip}/32 on the cloud + core VMs — you can run ansi-* now."

# The list is Infisical TF_VAR_ADMIN_SSH_KEYS — one `<device-name> <public-key>` per line (shared, no overrides).
# Targeted apply of each */aws VM root (needs SSM DHMC enabled in the region); tofu confirms each.
# Write the admin SSH key list to every AWS VM via SSM (no SSH needed) — exact set: a removed line is revoked
ssh-key:
    #!/usr/bin/env bash
    set -euo pipefail
    for r in $(find tofu -path '*/aws/versions.tf' -not -path 'tofu/network/*' -not -path '*/.terraform/*' | xargs -n1 dirname | sort); do
      # Only VMs that exist — a never-applied root would otherwise CREATE its VM here.
      managed=$(cd "$r" && infisical run --silent -- tofu state list </dev/null 2>/dev/null | grep -vcE '(^|\.)data\.' || true)
      if [ "${managed:-0}" -eq 0 ]; then echo "── skipping ${r#tofu/} (VM not created yet) ──"; continue; fi
      echo "── ${r#tofu/} ──"
      (cd "$r" && infisical run -- tofu apply -target=module.vm.aws_ssm_association.admin_ssh_keys)
    done
    echo "✓ key list pushed via SSM — it lands within minutes (up to ~30 on a VM not yet registered with SSM)."
    echo "  Check: ssh ubuntu@<cloud_ip / apw1_ip from \`just tf-output network/aws\`>"

# ================================ tofu ================================
# Every deployable folder under tofu/ — any dir holding a versions.tf (so nested layers like network/excloud
# and network/cloudflare are found; the bare network/ parent is not). modules/ and .terraform/ excluded.
tf_folders := `find tofu -name versions.tf -not -path '*/modules/*' -not -path '*/.terraform/*' 2>/dev/null | xargs -n1 dirname | sed 's|^tofu/||' | sort | tr '\n' ' '`

# tofu plan a folder (network/<provider> | network/cloudflare | cloud/<provider> | apwN/<provider>) — preview infra changes; picker menu if omitted
tf-plan folder="": (_tf "plan" folder)
# tofu apply a folder — create/update its infra (tofu then confirms); picker menu if omitted
tf-apply folder="": (_tf "apply" folder)
# tofu init a folder — run after a new folder / module / provider change; picker menu if omitted
tf-init folder="": (_tf "init" folder)
# Show a tofu folder's outputs (IPs, IDs, …); picker menu if omitted
tf-output folder="": (_tf "output" folder)
# tofu destroy a folder's resources (tofu then confirms yes/no); picker menu if omitted
tf-destroy folder="": (_tf "destroy" folder)

# Drift check — plan every tofu folder and print its "No changes" / "Plan:" summary
tf-plan-all:
    @for r in {{tf_folders}}; do echo "── $r ──"; (cd tofu/$r && infisical run --silent -- tofu plan -no-color 2>&1 | grep -iE "No changes|Plan:" | head -1) || true; done

# Format all tofu files (tofu fmt -recursive)
tf-fmt:
    cd tofu && tofu fmt -recursive

# (internal) run `tofu <cmd>` in a folder; pops a picker menu when folder is blank
_tf cmd folder:
    #!/usr/bin/env bash
    set -euo pipefail
    folder="{{folder}}"
    if [ -z "$folder" ]; then
      echo "Select a tofu folder to {{cmd}}:" >&2
      PS3="> "
      select folder in {{tf_folders}}; do [ -n "$folder" ] && break; done
    fi
    [ -d "tofu/$folder" ] || { echo "no tofu folder '$folder' — one of: {{tf_folders}}" >&2; exit 1; }
    cd "tofu/$folder" && infisical run -- tofu {{cmd}}

# ============================== ansible ===============================
# Every Ansible recipe targets a role's ACTIVE VM — the provider recorded in tofu state (tofu/network/cloudflare
# outputs vm_provider / vm_ip, from local.vm_provider in dns.tf). No provider argument, no IP in Infisical.
# One provider is active per role at a time; the ONLY command that touches a non-active VM is `just move`.

# Core roles: the top-level tofu role folders that run the core agent (apw1, dev1, …; auto-discovered).
core_envs := `ls -d tofu/*/ 2>/dev/null | xargs -n1 basename | grep -vxE 'modules|infisical|network|cloud' | sort -u | tr '\n' ' '`

# (internal) make a tofu folder readable on THIS machine: required tools present, and `tofu init` run once if the
# folder was never initialised here (.terraform/ is per-machine, not in git — a fresh clone can't read state).
_tf-ready folder:
    #!/usr/bin/env bash
    set -euo pipefail
    for c in tofu jq infisical; do
      command -v "$c" >/dev/null || { echo "missing '$c' on this machine — brew install opentofu jq infisical/get-cli/infisical" >&2; exit 1; }
    done
    cd "tofu/{{folder}}"
    if [ ! -f .terraform/terraform.tfstate ]; then
      echo "── first use of tofu/{{folder}} on this machine — running tofu init ──" >&2
      infisical run --silent -- tofu init -input=false </dev/null >/tmp/vritti-tf-init.log 2>&1 \
        || { echo "tofu init failed in tofu/{{folder}}:" >&2; tail -20 /tmp/vritti-tf-init.log >&2; \
             echo "(logged in to Infisical? 'infisical login --domain=https://infisical.vrittiai.com/api')" >&2; exit 1; }
    fi

# (internal) read one tofu output from a folder's state as JSON, showing the REAL error if it fails
_tf-output folder output:
    #!/usr/bin/env bash
    set -euo pipefail
    just _tf-ready "{{folder}}"
    cd "tofu/{{folder}}"
    if ! infisical run --silent -- tofu output -json {{output}} </dev/null 2>/tmp/vritti-tf-output.err; then
      echo "reading output '{{output}}' from tofu/{{folder}} failed:" >&2; tail -20 /tmp/vritti-tf-output.err >&2; exit 1
    fi

# (internal) the ACTIVE VM's IP for a role, from tofu state
_active-ip role:
    #!/usr/bin/env bash
    set -euo pipefail
    v=$(just _tf-output network/cloudflare vm_ip | jq -r --arg r "{{role}}" '.[$r] // empty')
    [ -n "$v" ] || { echo "'{{role}}' is not active on any provider (tofu/network/cloudflare output vm_ip: not in local.vm_provider, or not applied)" >&2; exit 1; }
    echo "$v"

# (internal) the provider a role is ACTIVE on, from tofu state
_active-provider role:
    #!/usr/bin/env bash
    set -euo pipefail
    v=$(just _tf-output network/cloudflare vm_provider | jq -r --arg r "{{role}}" '.[$r] // empty')
    [ -n "$v" ] || { echo "'{{role}}' is not active on any provider (tofu/network/cloudflare output vm_provider)" >&2; exit 1; }
    echo "$v"

# Actions on the cloud VM (whichever provider it's active on):
#   images  refresh the cloud-server image + cloud-web bundle in place (no migrations, infra untouched)
#   nginx   re-render the nginx config + hot reload
#   all     full converge — host + Postgres (on /opt/vritti/pgdata) + migrations + cloud-server + nginx + backups +
#           admin tunnel. Refuses on an EMPTY database unless 2nd arg `fresh` (brand-new environment only).
# Provision the ACTIVE cloud control-plane VM — images | nginx | all; menu if omitted
ansi-cloud cmd="" fresh="":
    #!/usr/bin/env bash
    set -euo pipefail
    cmd="{{cmd}}"; fresh="{{fresh}}"
    if [ -z "$cmd" ]; then
      echo "What to run on the cloud VM?" >&2
      actions=(
        "images  — refresh cloud-server image + cloud-web bundle in place (no migrations)"
        "nginx   — re-render nginx config + hot reload"
        "all     — full converge: host + Postgres + migrations + cloud-server + nginx + backups + admin tunnel"
      )
      PS3="action> "; select choice in "${actions[@]}"; do [ -n "${choice:-}" ] && cmd="${choice%% *}" && break; done
    fi
    extra=()
    case "$cmd" in
      images) pb=update-cloud-images.yml;;
      nginx)  pb=nginx.yml;;
      all)    pb=site.yml;;
      *) echo "ansi-cloud: action must be images | nginx | all (got '$cmd')" >&2; exit 1;;
    esac
    case "$fresh" in
      "") ;;
      fresh) [ "$cmd" = all ] || { echo "ansi-cloud: 'fresh' only applies to 'all'" >&2; exit 1; }; extra+=(-e fresh_db=true);;
      *) echo "ansi-cloud: 2nd arg must be 'fresh' or empty (got '$fresh')" >&2; exit 1;;
    esac
    ip=$(just _active-ip cloud); prov=$(just _active-provider cloud)
    echo "── $cmd → cloud (active on $prov: $ip) ──"
    cd ansible/cloud && infisical run -- ansible-playbook "$pb" -e "target_ip=$ip" ${extra[@]+"${extra[@]}"}

# FULL-provision a core role's ACTIVE VM — base + docker + agent (+ DbLab on dev VMs); picker menu if role omitted
ansi-core env="":
    #!/usr/bin/env bash
    set -euo pipefail
    sel="{{env}}"
    if [ -z "$sel" ]; then
      echo "Select a core role:" >&2; PS3="> "
      select sel in {{core_envs}}; do [ -n "$sel" ] && break; done
    fi
    ip=$(just _active-ip "$sel"); prov=$(just _active-provider "$sel")
    echo "── $sel (active on $prov: $ip) ──"
    cd ansible/core && infisical run --env="$sel" --path=/agent/ansible -- ansible-playbook site.yml -e "target_ip=$ip"

# Touches ONLY the cloudflared-tunnel container — never the agent or the deployment. The Cloudflare side
# (tunnel, DNS records, Access apps) is owned by tofu/network/cloudflare (zerotrust*.tf) and stays in place either
# way; stopping just detaches the connector, so the tunnel goes Inactive and every route stops resolving
# to this VM. The env's TUNNEL_ORIGIN_SERVICES (default postgres) must match that tunnel's ingress services.
#
# No env default on purpose — naming the deployment is what stops you opening the wrong one's services.
#
# Start/stop a core role's Access-gated tunnel on its ACTIVE VM — pass start|stop and the role; menus if omitted
ansi-core-apw1-tunnel action="" env="":
    #!/usr/bin/env bash
    set -euo pipefail
    act="{{action}}"
    if [ -z "$act" ]; then
      echo "Select an action:" >&2; PS3="> "
      select act in start stop; do [ -n "$act" ] && break; done
    fi
    case "$act" in start|stop) ;; *) echo "ansi-core-apw1-tunnel: action must be start | stop (got '$act')" >&2; exit 1;; esac
    sel="{{env}}"
    if [ -z "$sel" ]; then
      echo "Select a core role to $act the tunnel on:" >&2; PS3="> "
      select sel in {{core_envs}}; do [ -n "$sel" ] && break; done
    fi
    ip=$(just _active-ip "$sel")
    if [ "$act" = start ]; then
      # The token lives in the infrastructure project's tofu state; ansible/core is pinned to the
      # vritti-core project and has no R2 creds, so fetch it here and pass it through the env.
      echo "── reading ${sel}_tunnel_token from tofu/network/cloudflare ──"
      just _tf-ready network/cloudflare
      token=$(cd tofu/network/cloudflare && infisical run --silent -- tofu output -raw "${sel}_tunnel_token")
      [ -n "$token" ] || { echo "empty ${sel}_tunnel_token — does tofu/network/cloudflare define a tunnel for '${sel}', and has it been applied?" >&2; exit 1; }
      cd ansible/core && CF_TUNNEL_TOKEN="$token" \
        infisical run --env="$sel" --path=/agent/ansible -- \
        ansible-playbook apw1-tunnel.yml -e tunnel_action=start -e "target_ip=$ip"
    else
      cd ansible/core && infisical run --env="$sel" --path=/agent/ansible -- \
        ansible-playbook apw1-tunnel.yml -e tunnel_action=stop -e "target_ip=$ip"
    fi

# Roll a core role's agent (ACTIVE VM) to the latest image — force-pull latest-main + restart; enrollment kept
ansi-core-agent env="":
    #!/usr/bin/env bash
    set -euo pipefail
    sel="{{env}}"
    if [ -z "$sel" ]; then
      echo "Select a core role:" >&2; PS3="> "
      select sel in {{core_envs}}; do [ -n "$sel" ] && break; done
    fi
    ip=$(just _active-ip "$sel")
    cd ansible/core && infisical run --env="$sel" --path=/agent/ansible -- \
      ansible-playbook site.yml --tags agent -e agent_force_restart=true -e "target_ip=$ip"

# Re-enroll a core role's agent with a FRESH single-use token — wipes its credential + re-enrolls (regenerate the token first; confirms)
ansi-core-agent-re-enroll env="":
    #!/usr/bin/env bash
    set -euo pipefail
    sel="{{env}}"
    if [ -z "$sel" ]; then
      echo "Select a core role:" >&2; PS3="> "
      select sel in {{core_envs}}; do [ -n "$sel" ] && break; done
    fi
    ip=$(just _active-ip "$sel")
    read -r -p "Reset + RE-ENROLL the agent on '$sel' ($ip)? Wipes its cached credential and consumes a single-use enroll token. [y/N] " ok
    [ "$ok" = y ] || [ "$ok" = Y ] || { echo "aborted (no changes)"; exit 0; }
    cd ansible/core && infisical run --env="$sel" --path=/agent/ansible -- \
      ansible-playbook site.yml --tags agent -e agent_reset=true -e "target_ip=$ip"

# DbLab resets every role's password when it creates or resets a clone, except the user the clone was made with.
# This gives vritti_core_app and gitea dev1's passwords (dev1-shared /db), creating the gitea login + schema if the
# copy lacks them, so the dev1 deployment and dev-local (`pnpm db:tunnel:dev <port>` in vritti-core) can sign in.
# Make the clone with DB user vritti_core_owner and dev1-shared /db DB_OWNER_PASSWORD; run this again after a Reset.
# Give a DbLab clone on dev1 the app + gitea logins dev1 uses — pass the clone's port (6000-6009); asks if omitted
dblab-clone-prep port="":
    #!/usr/bin/env bash
    set -euo pipefail
    port="{{port}}"
    [ -n "$port" ] || read -r -p "Clone port (6000-6009): " port
    case "$port" in 600[0-9]) ;; *) echo "dblab-clone-prep: port must be 6000-6009 (got '$port')" >&2; exit 1;; esac
    ip=$(just _active-ip dev1)
    pw=$(cd ansible/core && infisical secrets get DB_OWNER_PASSWORD DB_APP_PASSWORD DB_GITEA_PASSWORD \
      --env=dev1-shared --path=/db --plain --silent)
    [ "$(printf '%s\n' "$pw" | grep -c .)" = 3 ] || { echo "could not read the three dev1-shared /db passwords" >&2; exit 1; }
    echo "── preparing the clone on port $port (dev1 $ip) ──"
    { printf '%s\n' "$pw"; cat <<'SQL'
    ALTER ROLE vritti_core_app WITH LOGIN PASSWORD :'app';
    SELECT 'CREATE ROLE gitea LOGIN' WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'gitea') \gexec
    ALTER ROLE gitea WITH LOGIN PASSWORD :'git';
    CREATE SCHEMA IF NOT EXISTS gitea AUTHORIZATION gitea;
    ALTER SCHEMA gitea OWNER TO gitea;
    GRANT CONNECT ON DATABASE vritti_apw1 TO gitea;
    SQL
    } | ssh -o BatchMode=yes -o ConnectTimeout=10 "ubuntu@$ip" "set -e; read -r OWN; read -r APP; read -r GIT
      c=\$(sudo docker ps -q --filter publish=$port | head -1)
      [ -n \"\$c\" ] || { echo 'no DbLab clone publishes port $port' >&2; exit 1; }
      sudo docker exec -i -e PGPASSWORD=\"\$OWN\" \"\$c\" psql \"host=127.0.0.1 port=$port user=vritti_core_owner dbname=vritti_apw1\" \
        -v ON_ERROR_STOP=1 -v app=\"\$APP\" -v git=\"\$GIT\""
    echo "── done: vritti_core_owner, vritti_core_app and gitea now sign in to the clone on $port with dev1's passwords ──"

# The ONLY command that touches a role's NON-active VM. Steps — each asks: [y]es / [s]kip (already done) / [q]uit:
#   1 prepare target host (no app/DB; core: + pre-pull images) — no downtime
#   2 STOP the old VM's stack + copy its data (cloud: the DB; core: stack data + agent identity) — DOWNTIME starts
#   3 start on the target (cloud: full play; core: the agent with its OLD identity, then wait for healthy)
#   4 flip DNS: vm_provider.<role> = <provider> in dns.tf → apply network/cloudflare (-refresh=false, fast) —
#     from here tofu state says the target is ACTIVE and every other recipe follows it
#   5 core roles with a tunnel: start it on the target
# then prints verify / rollback / cleanup. Prerequisite: the role exists on the target provider
# (its name in tofu/network/<provider> vms + tofu/<role>/<provider> applied) and SSH works (just ssh-key).
# Move a role (cloud, apw1, dev1 …) to another provider — stop, copy, start, flip DNS; asks before every step
move role="" to="":
    #!/usr/bin/env bash
    set -euo pipefail
    role="{{role}}"; to="{{to}}"
    roles=$(ls -d tofu/*/ | xargs -n1 basename | grep -vxE 'modules|infisical|network' | tr '\n' ' ')
    providers=$(ls -d tofu/network/*/ | xargs -n1 basename | grep -vx cloudflare | tr '\n' ' ')
    if [ -z "$role" ]; then PS3="role> "; select role in $roles; do [ -n "$role" ] && break; done; fi
    if [ -z "$to" ]; then PS3="move $role to> "; select to in $providers; do [ -n "$to" ] && break; done; fi
    { [ -d "tofu/$role" ] && [ -d "tofu/network/$to" ] && [ "$to" != cloudflare ]; } \
      || { echo "move: role must be one of: $roles/ provider one of: $providers(got '$role' → '$to')" >&2; exit 1; }
    from=$(just _active-provider "$role"); from_ip=$(just _active-ip "$role")
    [ "$from" != "$to" ] || { echo "move: '$role' is already active on $to — nothing to move" >&2; exit 1; }
    to_ip=$(just _tf-output "network/$to" ips 2>/dev/null | jq -r --arg r "$role" '.[$r] // empty')
    [ -n "$to_ip" ] || { echo "move: no '$role' IP in tofu/network/$to — add \"$role\" to its vms + apply, then apply tofu/$role/$to" >&2; exit 1; }
    ssh -o BatchMode=yes -o ConnectTimeout=10 "ubuntu@$to_ip" true \
      || { echo "move: cannot SSH to $to_ip — is tofu/$role/$to applied and your key pushed (just ssh-key)?" >&2; exit 1; }
    if [ "$role" = cloud ]; then kind=cloud; else kind=core; fi
    echo "════ move $role ($kind): $from ($from_ip)  →  $to ($to_ip) ════"
    step() {
      local a; read -r -p "── STEP $1 — [y]es / [s]kip / [q]uit: " a
      case "$a" in y|Y) return 0;; s|S) echo "   skipped"; return 1;; *) echo "quit — nothing more done (re-run 'just move $role $to' and skip what's done)"; exit 0;; esac
    }

    if step "1/5 prepare $to_ip — host only, no app/DB, NO downtime (~10 min)"; then
      if [ "$kind" = cloud ]; then
        (cd ansible/cloud && infisical run -- ansible-playbook site.yml --tags base,docker,tls,geoip -e "target_ip=$to_ip")
      else
        (cd ansible/core && infisical run --env="$role" --path=/agent/ansible -- ansible-playbook site.yml --skip-tags agent,dblab -e "target_ip=$to_ip")
        scripts/core-move.sh prepull "$from_ip" "$to_ip"
      fi
    fi

    if step "2/5 DOWNTIME STARTS — stop $role on $from ($from_ip) and copy its data to $to_ip"; then
      if [ "$kind" = cloud ]; then scripts/cloud-db-copy.sh "$from_ip" "$to_ip"; else scripts/core-move.sh copy "$from_ip" "$to_ip"; fi
    fi

    if step "3/5 start $role on $to_ip"; then
      if [ "$kind" = cloud ]; then
        (cd ansible/cloud && infisical run -- ansible-playbook site.yml -e "target_ip=$to_ip")
      else
        (cd ansible/core && infisical run --env="$role" --path=/agent/ansible -- ansible-playbook site.yml --tags agent,dblab -e agent_force_restart=true -e "target_ip=$to_ip")
        scripts/core-move.sh wait "$to_ip"
      fi
    fi

    if step "4/5 flip DNS — vm_provider.$role = \"$to\" → apply network/cloudflare (review: only $role's records → $to_ip)"; then
      sed -i '' -E "/vm_provider = \{/,/\}/ s/^([[:space:]]*$role[[:space:]]*=[[:space:]]*)\"[a-z0-9]+\"/\1\"$to\"/" tofu/network/cloudflare/dns.tf
      grep -A6 "vm_provider = {" tofu/network/cloudflare/dns.tf | sed -n '1,6p'
      (cd tofu/network/cloudflare && infisical run -- tofu apply -refresh=false)
      now=$(just _active-provider "$role")
      [ "$now" = "$to" ] && echo "✓ tofu state: $role is ACTIVE on $to" || echo "WARN: tofu state still says $role is on '$now'" >&2
    fi

    if [ "$kind" = core ]; then
      has_tunnel=$(cd tofu/network/cloudflare && infisical run --silent -- tofu output -json 2>/dev/null </dev/null | jq -r --arg o "${role}_tunnel_token" 'has($o)')
      if [ "$has_tunnel" = true ] && step "5/5 start $role's Zero-Trust tunnel connector on $to_ip"; then
        just ansi-core-apw1-tunnel start "$role"
      fi
    fi

    echo
    echo "════ $role → $to: verify ════"
    if [ "$kind" = cloud ]; then
      echo "  • cloud./api. load; admin. opens; core agents show connected; pgbackrest --stanza=cloud info = ok"
    else
      echo "  • storefronts/login on *.$role; a test payment + webhook; git clone over :2222 (no host-key warning)"
      echo "  • cloud admin: $role agent connected; the agent took a fresh local full backup"
    fi
    echo "════ rollback (only before $to takes real writes) ════"
    if [ "$kind" = cloud ]; then
      echo "  ssh ubuntu@$to_ip 'cd /opt/vritti && docker compose stop; docker stop cloudflared'"
      echo "  ssh ubuntu@$from_ip 'cd /opt/vritti && docker compose start && docker start cloudflared'"
    else
      echo "  ssh ubuntu@$to_ip 'sudo systemctl disable --now vritti-agent; docker stop \$(docker ps -q)'"
      echo "  ssh ubuntu@$from_ip 'sudo systemctl enable --now vritti-agent'"
    fi
    echo "  then: just move $role $from   (answer s to steps 1–3, y to 4)"
    echo "════ cleanup (after the rollback window) ════"
    echo "  just tf-destroy $role/$from     then remove \"$role\" from vms in tofu/network/$from/variables.tf → just tf-apply network/$from"

# ============================ web servers =============================
# Web servers are their own Infisical project — one env per server (ws1, ws2, …). The env name IS the
# server code, so the target is {env}.vrittiai.com; each env supplies WEB_SERVER_ID, ENROLL_TOKEN, GHCR_*.
# Run these from ansible/webserver (its .infisical.json pins the web-server project).

# FULL-provision a web-server VM — base + docker + ws-agent + first enroll. Pass the env (ws1); prompts if
# omitted. `user` = the SSH/deploy user (default ubuntu; e.g. `root` on Debian images) — prompts if omitted.
ansi-ws env="" user="":
    #!/usr/bin/env bash
    set -euo pipefail
    sel="{{env}}"; sel="${sel#env=}"
    [ -n "$sel" ] || read -r -p "Web server env (ws1, ws2, …): " sel
    u="{{user}}"; [ -n "$u" ] || { read -r -p "SSH user [ubuntu]: " u; u="${u:-ubuntu}"; }
    u="${u#user=}"
    cd ansible/webserver && infisical run --env="$sel" --path=/agent/ansible -- \
      ansible-playbook site.yml -e target_host="${sel}.vrittiai.com" -e deploy_user="$u"

# Roll a web server's ws-agent to the latest image — force-pull latest-main + restart; enrollment kept.
ansi-ws-agent env="" user="":
    #!/usr/bin/env bash
    set -euo pipefail
    sel="{{env}}"; sel="${sel#env=}"
    [ -n "$sel" ] || read -r -p "Web server env (ws1, ws2, …): " sel
    u="{{user}}"; [ -n "$u" ] || { read -r -p "SSH user [ubuntu]: " u; u="${u:-ubuntu}"; }
    u="${u#user=}"
    cd ansible/webserver && infisical run --env="$sel" --path=/agent/ansible -- \
      ansible-playbook site.yml --tags ws-agent -e target_host="${sel}.vrittiai.com" -e ws_agent_force_restart=true -e deploy_user="$u"

# Re-enroll a web server's ws-agent with a FRESH single-use token — wipes its credential + re-enrolls
# (regenerate the token in the admin console + update the env's ENROLL_TOKEN first; confirms).
ansi-ws-re-enroll env="" user="":
    #!/usr/bin/env bash
    set -euo pipefail
    sel="{{env}}"; sel="${sel#env=}"
    [ -n "$sel" ] || read -r -p "Web server env (ws1, ws2, …): " sel
    u="{{user}}"; [ -n "$u" ] || { read -r -p "SSH user [ubuntu]: " u; u="${u:-ubuntu}"; }
    u="${u#user=}"
    read -r -p "Reset + RE-ENROLL ws-agent on ${sel}.vrittiai.com? Wipes its cached credential and consumes a single-use enroll token. [y/N] " ok
    [ "$ok" = y ] || [ "$ok" = Y ] || { echo "aborted (no changes)"; exit 0; }
    cd ansible/webserver && infisical run --env="$sel" --path=/agent/ansible -- \
      ansible-playbook site.yml --tags ws-agent -e target_host="${sel}.vrittiai.com" -e ws_agent_reset=true -e deploy_user="$u"
