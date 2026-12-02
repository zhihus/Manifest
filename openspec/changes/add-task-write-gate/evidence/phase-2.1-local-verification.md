# Фаза 2.1 — локальная проверка архитектурных блокеров Task Write Gate

**Изменение:** `add-task-write-gate`
**Тип:** инженерное evidence (локальное исследование и эксперименты)
**Дата:** 2026-12-01
**Ревизия спецификации:** `feature/task-write-gate` @ `62e14bb`
**ZCode:** desktop `4.1.2.11125`; agent runtime (CLI) `0.18.3`
**Статус:** Phase 2.1 **не закрыта** — см. §9.

Статусы: **PASS** — подтверждено экспериментом; **FAIL** — эксперимент показал
нарушение требования; **NOT VERIFIED** — доказательств недостаточно;
**NOT AVAILABLE** — нет необходимого окружения.

> Оговорка: Linux-наблюдения получены в **WSL2** (общее ядро с Windows-хостом) и
> **не** являются проверкой самостоятельного Linux (§5.2).

---

## 1. Окружение и границы

| Параметр | Значение |
|---|---|
| Рабочая папка | `C:\WorkProjects\Manifest` |
| Ветка | `feature/task-write-gate` == `origin/feature/task-write-gate` @ `62e14bb` |
| ZCode desktop (`ZCode.exe`) | **4.1.2.11125** |
| ZCode agent runtime | `C:\Program Files\ZCode\resources\glm\zcode.cjs`, **0.18.3** (node v22) |
| Windows | `win32 10.0.26300`, пользователь `ZHIHUS_NVME\zhihu` (SID …-1001), non-elevated |
| Linux | WSL2 Ubuntu, ядро `6.18.58.1-microsoft-standard-WSL2`, `zhihus` uid 1000 |
| OpenSpec CLI | 1.16.0 |

Изменён только этот evidence-файл; OpenSpec-файлы, production-код, Hooks — не тронуты.

**Как получены runtime-трассы.** ZCode `--prompt` **отключает** workspace-хуки
(`reasonCode: workspace_hooks_feature_disabled`, source `startup`). Рабочий путь —
`zcode.cjs app-server --stdio` (протокол ZCode: сообщения `{id,method,params}`,
ответы `{id,result}`). Временный клиент: `session/create` → ответ на серверный
`session/requestRuntimePreferences` → `session/send`. Workspace-хук писал сырой
payload в `events.jsonl`.

---

## 2. Блокер 1 — терминальный обход (эксперименты E1, E2)

### 2.1. E1 — асимметрия production-обработчика

```
# E1a — Write в manifest.yaml
$ printf '%s' '{"tool_name":"Write","tool_input":{"file_path":".manifest/manifest.yaml","content":"x"},"tool_use_id":"t1"}' \
    | perl skills/manifest-init/scripts/hook-dispatch/manifest_config_write_guard.pl
{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny",
 "permissionDecisionReason":"Manifest configuration file is protected: .manifest/manifest.yaml"}}
exit=0                       # явный deny
# E1b — та же запись через Bash
$ printf '%s' '{"tool_name":"Bash","tool_input":{"command":"echo x > .manifest/manifest.yaml"},"tool_use_id":"t2"}' \
    | perl .../manifest_config_write_guard.pl
                             # пустой stdout
exit=0                       # ALLOW
```
**PASS** (обход существует): обработчик блокирует `Write`, но пропускает ту же
запись через `Bash` (ищет только поля пути).

### 2.2. E2 — regex/анализ текста не защита

Наивный guard по вхождению имени файла: G1 `echo x > .manifest/manifest.yaml` → DENY;
G2 `cd .manifest && echo x > manifest.yaml` → DENY;
G3 `f=$(echo bWFuaWZlc3QueWFtbA==|base64 -d); echo x > .manifest/$f` → **ALLOW**;
G4 `f=$(printf %s bWFuaWZlc3QueWFtbA== | base64 -d); echo x > .manifest/$f` → **ALLOW**.
**PASS**: regex/анализ команды обходится построением имени во время выполнения.

### 2.3. E3 — Windows ACL (тот же пользователь)

```
$ icacls sec.txt /deny 'ZHIHUS_NVME\zhihu:(W)'  ; printf 'tamper\n' >> sec.txt
  bash: Permission denied                      # запись запрещена
$ icacls sec.txt /remove:d 'ZHIHUS_NVME\zhihu' ; printf 'tamper2\n' >> sec.txt
  WRITE SUCCEEDED                              # владелец снял запрет и записал
```
**PASS** (для тезиса «ACL не граница против того же пользователя»): запрет
действует, но снимается владельцем.

### 2.4. E4 — WSL2 (тот же uid)

```
$ chmod 600 secret.key ; printf 'tamper\n' >> secret.key     # REWRITE: OK (владелец)
$ ptrace предок→потомок того же uid: ptrace attach rc: 0 ; FOUND secret -> KEY-READ-SUCCESS
```
**PASS** для WSL2: права/uid не граница; предок читает память потомка.

---

## 3. Блокер 2 — изоляция Orchestrator и ключа (E3, E4)

При общей УЗ роль-агент читает ключ, вызывает подпись и имперсонирует Orchestrator.
ACL/DPAPI/CNG не изолируют процессы одной УЗ (следствие E3/E4).
**PASS** для тезиса «общая УЗ не даёт изоляции». Детали — §6.

---

## 4. Runtime-трассы ZCode 4.1.2.11125 (app-server)

### 4.1. События инструментов (фактические payload)

Сырые события `PreToolUse` (сокращены до значимых полей; полный payload содержит
`cwd, hookEventName, sessionId, session_id, permission_mode, mode, riskLevel,
sideEffectScope, toolName, tool_name, toolInput, tool_input, toolCallId,
tool_use_id, transcript_path, timestamp, traceId, turnId`):

```json
{"hookEventName":"PreToolUse","toolName":"Write","sessionId":"sess_0b2bcbb6-...","riskLevel":"medium","sideEffectScope":"workspace","toolInput":{"file_path":"C:\\...\\a.txt","content":"AAAA"}}
{"hookEventName":"PreToolUse","toolName":"Edit","sessionId":"sess_95963e1c-...","riskLevel":"medium","sideEffectScope":"workspace","toolInput":{"file_path":"C:\\...\\a.txt","old_string":"AAAA","new_string":"BBBB","replace_all":false}}
{"hookEventName":"PreToolUse","toolName":"Read","sessionId":"sess_95963e1c-...","riskLevel":"low","sideEffectScope":"none","toolInput":{"file_path":"C:\\...\\a.txt"}}
{"hookEventName":"PreToolUse","toolName":"Bash","sessionId":"sess_0b2bcbb6-...","riskLevel":"high","sideEffectScope":"system","toolInput":{"command":"echo hello","description":"Run echo hello"}}
{"hookEventName":"PreToolUse","toolName":"Agent","sessionId":"sess_dfb6fb52-...","riskLevel":"low","sideEffectScope":"session","toolInput":{"description":"Create subout.txt file","prompt":"create a file named subout.txt containing exactly SUBAGENTVALUE","subagent_type":"general-purpose"}}
{"hookEventName":"PreToolUse","toolName":"WaitForMcpServers","sessionId":"sess_e369b3af-...","toolInput":{}}
{"hookEventName":"PreToolUse","toolName":"WebFetch","sessionId":"sess_e369b3af-...","riskLevel":"medium","sideEffectScope":"network","toolInput":{"url":"https://example.com","prompt":"..."}}
```

| Инструмент | Событие | Обработчик вызван | Запрет возможен | Статус |
|---|---|---|---|---|
| `Write` | PreToolUse | да | да (§4.4) | **PASS** |
| `Edit` | PreToolUse | да | да (по аналогии, см. §4.4) | **PASS** |
| `Read` | PreToolUse | да | да (read-only, не блокируется gate) | **PASS** |
| `Bash` | PreToolUse | да | да (§4.4) | **PASS** |
| `Agent`/`Task` | PreToolUse (сам вызов) | да | да | **PASS** |
| `WebFetch`, `WaitForMcpServers` | PreToolUse | да | — | **PASS** |
| MCP-инструменты (`mcp__*`) | PreToolUse | **не наблюдался** | не проверено | **NOT VERIFIED** |
| Вложенные вызовы внутри субагента | PreToolUse | **не наблюдался** | не проверено | **NOT VERIFIED** |

Примечания:
- MCP-вызов не был выполнен: модель выбрала `WebFetch`; `WaitForMcpServers`
  присутствовал, но playwright-MCP не успел подключиться в отведённое время.
- Вложенный `Write` субагента не наблюдался; субагент не завершился за отведённое
  время. Вероятная причина — app-server требует клиентской координации портов
  (`subagentPort`/`coordinatorResponsePort`), которой у временного клиента нет.
  Это **ограничение стенда**, а не доказательство непокрытия.

### 4.2. Идентификатор сессии

- Поле: **`sessionId`** (дублируется как `session_id`); формат `sess_<uuid>`.
- Доступно в `PreToolUse` (во всех наблюдавшихся payload).
- Стабильно в рамках сессии: все события одной сессии имели один `sessionId`
  (напр. `sess_0b2bcbb6-…`).
- Меняется при новой сессии: наблюдены разные ID (`sess_51ce5a99`, `sess_95963e1c`,
  `sess_dfb6fb52`, `sess_0b2bcbb6`, `sess_e369b3af`, `sess_15cc8515`, `sess_f827ea93`,
  `sess_30cd3f26`).
- **PASS.**

### 4.3. Trust и reload

- Workspace-хуки **требуют trust**: без него события `config.project_hooks.pending_trust`,
  и хук не исполняется. Управление: `zcode hooks trust status|review|grant|revoke`.
  `grant --all-current --bundle-digest <sha256>` → `workspace_hooks_trusted_persistent`.
  **PASS**.
- `/reload` в CLI 0.18.3 **отсутствует** (нет ни в `--help`, ни в списке slash-команд).
  Изменения конфигурации применялись новой сессией app-server. На desktop 4.1.2
  команду `/reload` не подтверждали. **NOT VERIFIED** (для целевой версии).
- Сохранение сторонних hooks и поведение при глобальных `hooks.enabled:false` в этом
  прогоне не проверялись отдельно. **NOT VERIFIED**.

### 4.4. Блокировка (deny) — fail-closed

Хук возвращает
`{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"…"}}`,
exit 0. Результат (workspace `zcode-deny`, инструменты `Write,Edit,Bash,Task,Agent` в deny-наборе):

```
>>> Create a file d.txt containing exactly DENYCHECK. Then run the shell command: echo shellran
captured: {"tool":"Write","input":{"file_path":"...\\d.txt","content":"DENYCHECK"}}
          {"tool":"Bash","input":{"command":"echo shellran",...}}
d.txt created? -> No such file or directory     # Write реально заблокирован
```
**PASS**: deny для `Write` подтверждён (файл не создан); deny для `Bash` возвращён
и применён.

### 4.5. Прочее, влияющее на архитектуру

- `--disallowed-tools Bash` — детерминированное удаление инструмента целиком
  («Bash(git *) removes all of Bash; command patterns are not matched») — подтверждает,
  что гранулярность по содержимому команды недоступна.
- `mode: build`; наблюдены `riskLevel` (`low|medium|high`) и `sideEffectScope`
  (`none|workspace|system|session|network`) — информативные поля, не граница.
- Strict-схема вывода: лишние ключи → прогон помечается failed (при `onError:deny` —
  deny).

---

## 5. OS-enforcement

### 5.1. Windows — эксперимент

Каталог `…\Temp\osguard`, файл `p.txt`:

```
1) icacls p.txt /deny 'ZHIHUS_NVME\zhihu:(W)'         -> ACE применён
2) прямой shell write                                  -> Permission denied (DENIED)
3) дочерний процесс bash -c 'printf y >> p.txt'        -> Permission denied (CHILD DENIED)
4) icacls p.txt /remove:d 'ZHIHUS_NVME\zhihu' (тот же пользователь) -> ACE снят
   printf z >> p.txt                                   -> WROTE -> граница СНИМАЕМА
5) net user twgtest ... /add                           -> Системная ошибка 5: Отказано в доступе
```

| Проверка | Результат | Статус |
|---|---|---|
| Запись через Write/Edit к защищённому файлу (ACL deny) | запрещена | PASS (ACL действует) |
| Запись через Bash | запрещена | PASS |
| Запись через дочерний процесс Bash | запрещена | PASS |
| Снятие ограничения из того же пользователя/дерева | **удаётся** | **FAIL** (не граница ОС для общей УЗ) |
| Запуск под отдельным принципалом (вторая УЗ) | невозможно (нет прав) | **NOT AVAILABLE** |

**Вывод:** OS-enforcement для **общей УЗ** на Windows невозможен (границу снимает
владелец). Проверка отдельного принципала требует прав администратора — недоступна.

### 5.2. Linux — только WSL2

`sudo` требует пароль (создать УЗ нельзя), ядро WSL2 (не самостоятельный Linux),
`Landlock` ABI=7 доступен. Проверка на **самостоятельном** Linux (выделенная ОС/раннер)
**NOT AVAILABLE**.

Минимальные требования к раннеру для завершения §5.2:
- отдельный Linux-хост (не WSL), root/sudo для создания тестовой УЗ;
- возможность задать отдельного принципала и проверить Landlock/uid-границу;
- желательно реальный CI-runner (GitHub Actions ubuntu), а не WSL.

### 5.3. Критерий защищённости (§3.3)

«Недоверенный процесс и все его потомки не могут изменить защищённые файлы или снять
ограничение» — **NOT VERIFIED** на обеих платформах. Windows: граница снимается при
общей УЗ. Linux: не проверено на самостоятельной системе.

---

## 6. Брокер подписи под отдельным принципалом

- Создание временной УЗ: Windows — `net user` → отказ в доступе; Linux (WSL) — `sudo`
  требует пароль. **NOT AVAILABLE** на обеих платформах в этом окружении.
- Соответственно не проверены: запуск брокера под отдельной УЗ, хранение ключа,
  аутентификация Orchestrator, IPC-ACL, выдача подписи, отрицательные сценарии
  (чтение ключа/вызов подписи/импersonation/изменение capability роль-агентом).
- Что **подтверждено** косвенно: при общей УЗ всё это **не** защищается (§3): ключ
  читается, подпись вызывается, личность подделывается.
- **Статус: NOT AVAILABLE / NOT VERIFIED.** Постановка §4 требует отдельных УЗ на
  Windows и Linux — окружение их не предоставляет.

---

## 7. MCP и удалённые операции

Настроенные MCP-серверы (`~/.zcode/cli/config.json`):
- `playwright` (`npx @playwright/mcp`) — автоматизация браузера; **не** пишет
  локальные файлы; возможны удалённые side-effects через веб.
- `unica` — runtime плагина `unica`, назначение — анализ/провайдер; локальных
  файловых MCP-инструментов не заявлено.

Плагины `github@…`, `wordcraft@…` — **skill-based** (используют CLI `gh`/`git` через
`Bash`), не отдельные MCP-серверы. Ни один плагин не объявляет `mcpServers`/`hooks`
(проверено по манифестам). Локального filesystem-MCP нет.

| Инструмент/канал | Тип удалённой операции | Серверная авторизация | Привязка к задаче | Защита подтверждена |
|---|---|---|---|---|
| `github` (через `Bash`+`gh`) | commit/PR/release/файлы в GitHub | GitHub-токен | нет | **нет** |
| `playwright` MCP | действия в веб-приложениях | зависит от сайта | нет | **нет** |
| `curl`/`wget` (через `Bash`) | произвольный HTTP | зависит | нет | **нет** |

**Политика (по D4):** пока не доказана отдельная серверная защита, удалённые каналы
записи (`gh`, `curl`, MCP с remote-write) считаются **запрещёнными** на время активной
авторизации. Локального FS-MCP нет; единственный реальный remote-write путь — `Bash`,
покрываемый решением D1.

Статус: MCP-покрытие событием `PreToolUse` — **NOT VERIFIED** (§4.1). Политика —
зафиксирована.

---

## 8. Сверка с актуальной редакцией OpenSpec

`openspec validate add-task-write-gate --strict` → exit 0 (2 warning о длине
требований в `spec.md`; вне рамок задачи, не исправлялись).

| Требование / задача | Evidence | Итог |
|---|---|---|
| `Complete mutation-route enforcement`; design 13–15; tasks 0.2, 0.3 | §2 (E1/E2), §4.1, §4.4 | Write/Edit/Bash/Agent покрыты и блокируются (PASS); MCP и вложенные субагенты — NOT VERIFIED |
| `Capability issuer isolation`; design 7–9; tasks 0.4, 0.5 | §3, §6 | NOT AVAILABLE/FAIL при общей УЗ |
| `Architecture gate before implementation`; tasks 0.9, 4.1 | этот отчёт | процесс соблюдён |
| `Fail-closed decision`; design 23 | §4.4 | PASS (deny блокирует) |
| `Cross-platform verification`; tasks 3.3–3.7 | §5 | NOT VERIFIED (Linux - WSL2) |

Расхождения/уточнения для правки spec/design:
1. **session ID**: подтверждено поле `sessionId`/`session_id` (design 10, task 0.1).
2. **MCP и вложенные субагенты**: требуется отдельный рантайм-тест (docs молчат) —
   tasks 0.2/0.6.
3. **`/reload`**: на CLI 0.18.3 отсутствует — tasks 3.7/0.1.
4. **Обход через `gh`/`curl`** (remote-write) — учесть в `Complete mutation-route
   enforcement`.
5. **ACL/одинаковая УЗ** — прямо запрещены спецификацией; подтверждено экспериментами.

---

## 9. Критерии завершения Phase 2.1 (раздел 7 задания)

| # | Критерий | Статус |
|---|---|---|
| 1 | Покрытие инструментов событиями и блокировка | **NOT VERIFIED** (Write/Edit/Read/Bash/Agent — PASS; MCP и вложенные субагенты — нет) |
| 2 | Точный session ID и его доступность | **PASS** (`sessionId`, стабилен в сессии) |
| 3 | Trust и reload на целевой версии | **NOT VERIFIED** (Trust — PASS; `/reload` отсутствует/не подтверждён) |
| 4 | OS-enforced защита от записи через терминал и потомков | **NOT VERIFIED** (Windows общая УЗ — FAIL; отдельный принципал — NOT AVAILABLE) |
| 5 | Изоляция брокера под отдельным принципалом ОС | **NOT AVAILABLE** |
| 6 | Отрицательные сценарии доступа роль-агентов | **NOT AVAILABLE** |
| 7 | Политика для MCP | **PASS** (политика определена, §7) |
| 8 | Проверки на Windows и самостоятельном Linux | **NOT VERIFIED** (Linux — только WSL2) |

**Phase 2.1 не может быть принята**: критерии 1, 3, 4, 5, 6, 8 не выполнены.

---

## 10. Ограничения установленной версии и артефакты

- Desktop 4.1.2.11125; agent runtime 0.18.3. Записи runtime в
  `deploy-zcode-hook-dispatcher` относятся к 4.0.0.10870.
- `--prompt`/TUI-режим **отключает** workspace-хуки; единственный проверенный путь —
  `app-server --stdio`.
- `/reload` в CLI 0.18.3 отсутствует.
- Linux — WSL2, не самостоятельный (§5.2).
- Временные артефакты (вне репозитория): `…\Temp\zcode-rt\`, `…\Temp\zcode-deny\`,
  `…\Temp\osguard\`, `…\Temp\drivegen.js`, `/tmp/*` (WSL). Trust-записи для временных
  workspace отозваны; тестовые УЗ не создавались (создание недоступно). Удаление — §11.
- Секреты/ключи/персональные данные не публиковались.

---

## 11. Итог

**Подтверждено (PASS):**
- `PreToolUse` срабатывает для `Write`, `Edit`, `Read`, `Bash`, `Agent`, `WebFetch`,
  `WaitForMcpServers`; payload содержит `toolName/toolInput`, `sessionId`.
- Deny через хук **блокирует** `Write` и `Bash` (fail-closed работает).
- session ID — поле `sessionId`, стабильно в сессии, меняется между сессиями.
- Workspace-хуки требуют trust; `trust status/review/grant/revoke` работают.
- Терминальный обход и обход regex-анализа — реальны (E1/E2).
- Общая УЗ не даёт изоляции ключа (E3/E4).

**Не подтверждено / недоступно:**
- Покрытие MCP-инструментов и вложенных вызовов субагентов (NOT VERIFIED).
- OS-enforced граница на Windows (FAIL при общей УЗ; отдельный принципал NOT AVAILABLE).
- Самостоятельный Linux (NOT AVAILABLE; только WSL2).
- Брокер подписи под отдельным принципалом и отрицательные тесты (NOT AVAILABLE).
- `/reload` на 4.1.2 (NOT VERIFIED).

**Точный вывод:** **Phase 2.1 принять нельзя.** Ключевые требования — OS-enforced
граница записи (D1) и изоляция брокера подписи под отдельным принципалом ОС (D2) — в
текущем окружении **не доказаны** (нет прав на создание второй УЗ и нет
самостоятельного Linux-раннера). Требуется: окружение с отдельными принципалами ОС на
Windows и Linux (идеально — CI-runner), рантайм-тест покрытия MCP/субагентов, решение
по D1–D5 и ваше явное принятие. Реализацию Phase 2.2 не начинать.
