# Лабораторная работа №2 — Docker

## Цель работы

Упаковать сервис из Лабораторной работы №0 (ветеринарная база кошек) в Docker-образы, сравнить «плохую» и «хорошую» практики сборки, настроить многоконтейнерное окружение через `docker compose` с разделением сетей и сохранением данных.

---

## Ход работы

### 1. Подготовка окружения и установка Docker

Сначала я проверила, установлен ли Docker на моем Mac. В терминале команда `docker --version` не сработала, так как приложение еще не было запущено.

<img width="678" height="28" alt="image" src="https://github.com/user-attachments/assets/84228680-ad73-4fa6-8207-ca34dbaf67b5" />

Я скачала и установила Docker Desktop.

<img width="1712" height="1270" alt="image" src="https://github.com/user-attachments/assets/225809c0-f9c7-4f59-9c91-d64cd2ad355c" />

Также встретила животных на своем пути.

<img width="1554" height="964" alt="image" src="https://github.com/user-attachments/assets/54e5be48-93d5-4ae1-af8c-833193d65256" />


<img width="2510" height="1400" alt="image" src="https://github.com/user-attachments/assets/abd2d1bc-75f1-46a0-a613-3a96bf6f027b" />

После запуска приложения я снова попыталась проверить версию в терминале, но снова получила ошибку «command not found». Пришлось перезапустить окно терминала, чтобы переменные окружения обновились. Только после этого версия отобразилась корректно (29.9.3).

<img width="800" height="30" alt="image" src="https://github.com/user-attachments/assets/fcf31ed6-3f93-467d-9637-cc381e413637" />

### 2. Подготовка проекта и сборка JAR

Для начала мне нужно было убедиться, что проект собирается корректно. Я исправила конфигурацию `build.gradle.kts`, указав правильный main-класс:

```kotlin
application {
    mainClass.set("com.example.MainKt")
}
```

Затем я сделала скрипт Gradle исполняемым и проверила доступные задачи:

```bash
chmod +x gradlew
./gradlew tasks --all | grep -E 'buildFatJar|shadowJar'
```

<img width="1122" height="60" alt="image" src="https://github.com/user-attachments/assets/2fc365c1-ca95-4a00-8bd1-58a991f2fb9e" />

Сборка прошла успешно:

```bash
./gradlew buildFatJar
```

<img width="974" height="70" alt="image" src="https://github.com/user-attachments/assets/a483f4e1-92cd-4000-a20a-8971af039ed8" />

Проверила наличие собранного JAR-файла:

```bash
ls -lh build/libs/
```

<img width="1130" height="60" alt="image" src="https://github.com/user-attachments/assets/afbca2a1-7a7a-4781-8827-0b9ae68f849f" />

Мне нужен был именно fat-jar, потому что внутри Docker-контейнера не будет Gradle и интернета для скачивания зависимостей. Приложение должно быть полностью самодостаточным, и размер файла в 17 МБ подтвердил, что все библиотеки упакованы внутрь.

### 3. Создание файлов для Docker

Я подготовила структуру папок для фронтенда и nginx:

```bash
mkdir -p frontend/html
mkdir -p nginx
cp src/main/resources/static/index.html frontend/html/
ls frontend/html/
```

<img width="672" height="30" alt="image" src="https://github.com/user-attachments/assets/7456f03a-3b58-4594-9c62-6153d72dec5d" />

Создала файл `.dockerignore`, чтобы исключить лишние файлы из контекста сборки:

```text
.git
.gradle
build
.idea
.vscode
.DS_Store
*.iml
*.log
```

Я добавила эти исключения, потому что Docker отправляет всю текущую директорию демону перед сборкой. Если не игнорировать `.git`, `.idea` и `build`, размер передаваемых данных вырастет на сотни мегабайт, а история коммитов может попасть в образ — это риск утечки информации.

#### Плохой Dockerfile (`Dockerfile.bad`)

Реализовала несколько bad practices: использование тяжелого образа с JDK вместо JRE, запуск от root, отсутствие multi-stage build, копирование всего проекта сразу (ломает кеш).

```dockerfile
FROM gradle:8.14.3-jdk21
WORKDIR /app
COPY . .
RUN chmod +x gradlew && ./gradlew buildFatJar
EXPOSE 8080
CMD ["java", "-jar", "build/libs/devops-lab0-all.jar"]
```

Я специально сделала этот Dockerfile «плохим», чтобы потом было с чем сравнивать. Здесь нет разделения на этапы сборки и запуска, поэтому в финальный образ попадают исходники, Gradle и кеш зависимостей. Кроме того, `COPY . .` до сборки означает, что любое изменение любого файла сбрасывает кеш, и Gradle заново скачивает все зависимости.

#### Хороший Dockerfile (`Dockerfile.good`)

Здесь я хотела использовать multi-stage build, отдельного пользователя и фиксированные версии. Но столкнулась с несколькими проблемами. 

```dockerfile
# ЭТАП 1. СБОРКА ПРИЛОЖЕНИЯ
FROM gradle:8.14.3-jdk21 AS builder

WORKDIR /home/gradle/project

# Сначала копируем только файлы Gradle
COPY --chown=gradle:gradle gradlew settings.gradle.kts build.gradle.kts ./
COPY --chown=gradle:gradle gradle ./gradle

USER gradle

# Загружаем зависимости отдельным слоем
RUN ./gradlew dependencies --no-daemon

# Теперь копируем исходный код
COPY --chown=gradle:gradle src ./src

# Собираем приложение
RUN ./gradlew buildFatJar --no-daemon


# ЭТАП 2. ЗАПУСК ПРИЛОЖЕНИЯ
FROM eclipse-temurin:21-jre-jammy

# Устанавливаем curl для HEALTHCHECK
RUN apt-get update \
    && apt-get install -y --no-install-recommends curl \
    && rm -rf /var/lib/apt/lists/*

# Создаём обычного пользователя
RUN groupadd --system app \
    && useradd --system --gid app --home-dir /app \
       --shell /usr/sbin/nologin app \
    && mkdir -p /app \
    && chown app:app /app

WORKDIR /app

# Копируем только готовый JAR
COPY --from=builder --chown=app:app \
    /home/gradle/project/build/libs/devops-lab0-all.jar \
    /app/app.jar

# Запускаем не от root
USER app

EXPOSE 8080

# Проверяем работоспособность Backend
HEALTHCHECK --interval=30s --timeout=5s --start-period=40s --retries=3 \
    CMD curl -fsS http://127.0.0.1:8080/api/health || exit 1

ENTRYPOINT ["java", "-jar", "/app/app.jar"]
```

**Проблема со сборкой хорошего образа:**
При первой попытке сборки `Dockerfile.good` я получила ошибку прав доступа к директории `.gradle`. Gradle не мог создать кеш файлов, потому что мы переключились на пользователя `gradle`, но права на рабочую директорию остались у root.

<img width="2058" height="466" alt="image" src="https://github.com/user-attachments/assets/6308c1dc-4b27-4b7e-bbc5-f22b5bb5da45" />

Я пыталась добавить `chmod +x gradlew` перед сменой пользователя, но это не помогло. Ошибка сохранялась: `Cannot create directory '/home/gradle/project/.gradle/8.14/fileHashes'`.

Только после добавления команды `RUN chown -R gradle:gradle /home/gradle/project` сборка прошла успешно. Это был важный урок о правах доступа в Docker.

<img width="1488" height="338" alt="image" src="https://github.com/user-attachments/assets/d7a147d3-f2dc-4106-ae62-b35d2d67f583" />

Я поняла, что проблема была в том, что `WORKDIR` создает директорию от имени root, а потом я переключаюсь на пользователя `gradle`, который не имеет прав писать в эту папку. Команда `chown -R` решила проблему, передав права на всю рабочую директорию пользователю `gradle`.

#### Фронтенд и Nginx

Создала `frontend/Dockerfile`:

```dockerfile
FROM nginx:1.28-alpine
COPY frontend/html/ /usr/share/nginx/html/
COPY nginx/default.conf /etc/nginx/conf.d/default.conf
```

И конфиг `nginx/default.conf` для проксирования запросов к бэкенду:

```nginx
server {
    listen 80;
    server_name localhost;

    root /usr/share/nginx/html;
    index index.html;

    location / {
        try_files $uri $uri/ /index.html;
    }

    location /api/ {
        proxy_pass http://backend:8080/api/;

        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
```

Nginx нужен мне как reverse proxy, чтобы объединить фронтенд и бэкенд на одном порту. Директива `try_files ... /index.html` необходима для SPA: при обновлении страницы по внутреннему роуту Nginx отдает `index.html`, а маршрутизацию берет на себя JavaScript. Проксирование `/api/` на `http://backend:8080` использует DNS-резолвинг Docker Compose: имя сервиса `backend` автоматически резолвится во внутренний IP контейнера.

### 4. Docker Compose

Написала `docker-compose.yml`. Здесь важно было настроить сети так, чтобы фронтенд не имел прямого доступа к базе данных.

```yaml
services:

  # 1. DATABASE
  db:
    image: postgres:16-alpine
    container_name: vet-db

    environment:
      POSTGRES_DB: vet_clinic
      POSTGRES_USER: vet_user
      POSTGRES_PASSWORD: vet_password

    volumes:
      - postgres_data:/var/lib/postgresql/data

    networks:
      - backend-network

    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U vet_user -d vet_clinic"]
      interval: 10s
      timeout: 5s
      retries: 5

    restart: unless-stopped


  # 2. BACKEND
  backend:
    build:
      context: .
      dockerfile: Dockerfile.good

    container_name: vet-backend

    environment:
      PORT: 8080
      DB_URL: jdbc:postgresql://db:5432/vet_clinic
      DB_USER: vet_user
      DB_PASSWORD: vet_password

    expose:
      - "8080"

    depends_on:
      db:
        condition: service_healthy

    networks:
      - frontend-network
      - backend-network

    restart: unless-stopped


  # 3. FRONTEND
  frontend:
    build:
      context: .
      dockerfile: frontend/Dockerfile

    container_name: vet-frontend

    ports:
      - "8088:80"

    depends_on:
      backend:
        condition: service_healthy

    networks:
      - frontend-network

    restart: unless-stopped


# ИМЕНОВАННЫЙ ТОМ
volumes:
  postgres_data:


# СЕТИ
networks:
  frontend-network:
    driver: bridge

  backend-network:
    driver: bridge
    internal: true
```

Проверила версию compose:

<img width="902" height="24" alt="image" src="https://github.com/user-attachments/assets/5c24c334-661b-4fc1-a457-b5a63cad06ad" />

Я настроила две отдельные сети: `frontend-network` и `backend-network`. Бэкенд подключен к обеим, выступая мостом между фронтендом и БД. Сеть `backend-network` помечена как `internal: true`, что делает её недоступной извне. Директива `depends_on` с `condition: service_healthy` гарантирует, что бэкенд начнет запускаться только после готовности PostgreSQL. Использование `expose` вместо `ports` для бэкенда означает, что порт 8080 доступен только внутри Docker-сетей, но не проброшен на хост-машину — это дополнительная мера безопасности.

### 5. Сборка образов и сравнение

Собрала «плохой» образ и затем собрала «хороший» образ (команды идентичны, отличается только имя файла):

```bash
docker build -f Dockerfile.bad -t vet-backend:bad .
```

Сравнила размеры образов. Разница колоссальная: 2.55GB против 427MB.

<img width="2122" height="118" alt="image" src="https://github.com/user-attachments/assets/7cc8d2a5-51f4-47eb-ac80-f44e04fcee5c" />

Разница в 2.1 ГБ объясняется тремя факторами: замена JDK на JRE экономит ~800 МБ, multi-stage build исключает Gradle, исходники и кеш зависимостей (~1 ГБ), а очистка apt-cache в слое установки curl убирает еще ~100 МБ. Для production-среды это критично: меньший образ быстрее деплоится и снижает поверхность атаки.

### 6. Тестирование контейнеров и отладка

Попробовала запустить «хороший» контейнер отдельно для проверки `whoami`.

```bash
docker run -d --name test-backend -p 8080:8080 vet-backend:good
```

Контейнер сразу упал.

<img width="1904" height="224" alt="image" src="https://github.com/user-attachments/assets/f83a6cb6-9b8e-4439-9c73-afdc0f78508f" />

Запустила на другом порту.:

```bash
docker run -d --name test-backend -p 8081:8080 vet-backend:good
```

Отобразилось:

<img width="1508" height="28" alt="image" src="https://github.com/user-attachments/assets/93287494-db02-4a91-a472-b3b9e1b7915d" />

Я на правильном пути! Продолжаю. Но попытка выполнить 

```bash
docker exec test-backend whoami 
```

выдавала ошибку, что контейнер не запущен.

<img width="1856" height="30" alt="image" src="https://github.com/user-attachments/assets/7e713a9e-6fec-4f36-b5ec-ee029878c5a1" />

Понимаю, что он сразу завершился при запуске. Посмотрела логи:

```bash
docker logs test-backend
```

Ошибка: `ClassNotFoundException: com.example.ApplicationKt`:

<img width="1358" height="56" alt="image" src="https://github.com/user-attachments/assets/457684bd-39b4-43cb-a0ef-e80aec49a59e" />

Но же это исправила еще в начале лабораторной работы.. Видимо изменения не подтянулись в сборку. Я удалила контейнер, почистила сборку Gradle (`./gradlew clean buildFatJar`), пересобрала образы, но ошибка повторялась.

И тут до меня дошло..

**Проблема:** Я изменила имя класса в IDEA на `MainKt`, но забыла сохранить файл на диск!  

После того как я вручную проверила файл через `nano` и убедилась, что там `MainKt`, и пересобрала всё с чистого листа, проблема с классом ушла. Но появилась новая — подключение к БД.

Запустила контейнер с переменными окружения для подключения к локальной БД:

```bash
docker run -d --name test-backend -p 8081:8080 -e DB_URL=jdbc:postgresql://host.docker.internal:5432/vet_clinic -e DB_USER=vet_user -e DB_PASSWORD=vet_password vet-backend:good
```

Контейнер снова падал. В логах была ошибка: `FATAL: role "vet_user" does not exist`.

<img width="1858" height="164" alt="image" src="https://github.com/user-attachments/assets/5570df6e-bce6-4ea6-9116-2fc186ae3b5f" />

Выяснилось, что у меня локально запущен PostgreSQL через Homebrew, который слушает тот же порт, и Docker пытается подключиться к нему, но там нет такого пользователя.

<img width="1652" height="110" alt="image" src="https://github.com/user-attachments/assets/c2164bdf-7830-4500-b485-f5fb15584825" />

Я остановила локальный PostgreSQL:

```bash
brew services stop postgresql@16
```

<img width="1766" height="34" alt="image" src="https://github.com/user-attachments/assets/20509fd5-c4bb-4b3f-ba06-da85f6f715b3" />

Удалила старый контейнер и запустила новый. На этот раз он заработал! Проверка `whoami` вернула `app`, как и требовалось.

<img width="456" height="28" alt="image" src="https://github.com/user-attachments/assets/a597778f-6717-4874-bd39-995d95c97486" />

### 7. Проверка кеширования

Чтобы показать разницу в скорости сборки при изменении кода, я добавила комментарий в `Main.kt`.

<img width="762" height="134" alt="image" src="https://github.com/user-attachments/assets/b9c62744-18fa-469b-be89-488781a8b291" />

Сборка «плохого» образа заняла **1 минуту 20 секунд**:

<img width="1678" height="30" alt="image" src="https://github.com/user-attachments/assets/1edf99ea-23e9-4366-9b99-0383db24ec4c" />

Сборка «хорошего» образа заняла всего **21 секунду**, так как слой с зависимостями был взят из кеша:

<img width="1494" height="34" alt="image" src="https://github.com/user-attachments/assets/a962ec6c-7946-478d-8cd6-22e74580e485" />

Docker кеширует каждый слой отдельно. В плохом Dockerfile единственная инструкция `COPY . .` объединяет все файлы, поэтому любое изменение кода инвалидирует этот слой и все последующие. В хорошем Dockerfile слои разделены: изменение `src/` затрагивает только слой копирования исходников и слой сборки, но слой загрузки зависимостей остается валидным. Экономия в 59 секунд — это время, которое Gradle не тратит на повторное разрешение и скачивание артефактов.

### 8. Запуск стека через Docker Compose

Запустила весь стек:

```bash
docker compose up --build -d
```

Сначала были проблемы с сетью, отключила VPN, но стало хуже, была бесконечная загрузка. Понимаю, что надо наоборот включить VPN и ожидать успешной попытки. Также пришлось перезапустить контейнеры. В итоге все три сервиса поднялись.

<img width="1466" height="280" alt="image" src="https://github.com/user-attachments/assets/3b85007f-081d-44f2-88d7-12dc680ad581" />

Проверила статус контейнеров:

<img width="2218" height="116" alt="image" src="https://github.com/user-attachments/assets/6f20a959-95b0-4297-a2e5-0ecd68a1454b" />

Открыла приложение в браузере по адресу `http://localhost:8088/`. Добавила кота «Рыжик».

<img width="1618" height="448" alt="image" src="https://github.com/user-attachments/assets/3607202b-d724-43cd-8c2a-86b57ade17a8" />
<img width="1608" height="532" alt="image" src="https://github.com/user-attachments/assets/170ae6c7-081f-4d1f-969c-a6df803cdb07" />

Проверила Healthcheck бэкенда через curl:

<img width="702" height="32" alt="image" src="https://github.com/user-attachments/assets/d8a0d702-bd6b-4fd7-816c-c1ffadeefbd6" />

### 9. Проверка сохранения данных (Volumes)

Удалила контейнер с базой данных, чтобы проверить, сохранятся ли данные:

```bash
docker compose rm -sf db
```

<img width="772" height="90" alt="image" src="https://github.com/user-attachments/assets/c08c0dfa-9709-45e4-bb7f-e2f7f51ec050" />

Обновила страницу в браузере — кот пропал, так как бэкенд не мог подключиться к БД.

<img width="1574" height="392" alt="image" src="https://github.com/user-attachments/assets/f64ffed4-a341-4ff5-826d-19e39bcd33fe" />

Проверила, что именованный том `lab0_postgres_data` существует:

<img width="1218" height="142" alt="image" src="https://github.com/user-attachments/assets/f68d6ba0-ccd9-4a96-8db2-efb60200ea3d" />

Подняла базу данных заново:

```bash
docker compose up -d db
```

<img width="924" height="58" alt="image" src="https://github.com/user-attachments/assets/53f80acc-0d1e-4ac0-b757-a93fedd63875" />

Проверила статус:

<img width="2208" height="116" alt="image" src="https://github.com/user-attachments/assets/537be278-a433-4e4e-860e-966592b7c3ab" />

Наш Рыжик вернулся на страницу! Данные сохранились благодаря тому.

<img width="1594" height="510" alt="image" src="https://github.com/user-attachments/assets/aa3d5c3d-9176-4319-89c7-12d439ba732f" />

Этот эксперимент демонстрирует фундаментальный принцип контейнеризации: контейнеры должны быть эфемерными, а состояние — вынесенным во внешние хранилища. Именованный том `postgres_data` живет независимо от жизненного цикла контейнера. Команда `docker compose rm -sf` удаляет только контейнер, но не том. При повторном создании контейнера PostgreSQL монтирует тот же том и находит существующие данные.

### 10. Проверка сетевой изоляции

Проверила списки сетей:

<img width="1412" height="168" alt="image" src="https://github.com/user-attachments/assets/82cb2d80-f020-4428-85a2-3b6c2ad82877" />

Инспектировала контейнеры, чтобы увидеть, в каких сетях они находятся.
Frontend только в `frontend-network`:

<img width="1656" height="702" alt="image" src="https://github.com/user-attachments/assets/22acc9d6-c302-4594-9fe5-0009ca9fdd16" />

Backend в обеих сетях (`frontend-network` и `backend-network`):

<img width="1662" height="1124" alt="image" src="https://github.com/user-attachments/assets/2c6cbff7-6cc1-41df-9231-6ec671df8392" />

DB только в `backend-network`:

<img width="1344" height="704" alt="image" src="https://github.com/user-attachments/assets/efab9ab6-cff1-42da-9283-8e45737e8cdf" />

Попробовала пингануть базу данных из контейнера фронтенда. 

```bash
docker compose exec frontend sh -c "nc -z -w 3 db 5432"
```

Получила ошибку `bad address 'db'`, что подтверждает изоляцию: фронтенд не видит базу данных.

<img width="1510" height="112" alt="image" src="https://github.com/user-attachments/assets/1199f292-e894-4bb2-aea3-bf5a0b19acf8" />

Ошибка `bad address 'db'` возникает потому, что встроенный DNS-сервер Docker резолвит имена сервисов только в рамках одной сети. Поскольку `frontend` и `db` находятся в разных сетях, имя `db` просто не существует в DNS-пространстве контейнера `frontend`. Это надежнее, чем firewall-правила: даже если злоумышленник получит доступ к фронтенд-контейнеру, он физически не сможет обратиться к базе данных по имени.

### 11. Финальные проверки

Проверила пользователя в бэкенде:

```bash
docker exec vet-backend whoami
```

Ответ:

<img width="674" height="36" alt="image" src="https://github.com/user-attachments/assets/711bdf2c-036c-4af8-9428-c77334ab79da" />

Проверила статус healthcheck для бэкенда и базы данных:

<img width="644" height="28" alt="image" src="https://github.com/user-attachments/assets/eccf1192-bc06-4942-8de4-f4061913cb97" />
<img width="644" height="28" alt="image" src="https://github.com/user-attachments/assets/f0b5e4d6-6d8d-4b45-8cdd-9a1ef6181cc1" />

Проверила список томов еще раз:

<img width="1350" height="144" alt="image" src="https://github.com/user-attachments/assets/fd7adeaa-4e76-46a0-971d-9e9712f64413" />

## Итоги

Сборка «хорошего» образа превратилась в настоящий квест: я долго билась с ошибкой прав доступа Gradle внутри контейнера и паниковала из-за `ClassNotFoundException`, пока не осознала, что просто забыла сохранить изменения в IDEA. Отдельным испытанием стал конфликт с локальным PostgreSQL, который упорно мешал подключению, но после его остановки и тщательной отладки я наконец увидела заветное `app` вместо `root`. Этот опыт эффективно научил меня внимательнее следить за контекстом сборки, правами пользователей и изоляцией окружения, чтобы Docker не превращался в черный ящик с непонятными ошибками.


# Лабораторная работа №2* — Устойчивый стек (задание со звёздочкой)

## Цель работы

Настроить самовосстановление сервисов при сбоях и подобрать лимиты ресурсов (CPU/память), при которых приложение стабильно работает под нагрузкой. Необходимо продемонстрировать, что Docker способен автоматически восстанавливать упавшие компоненты, а также найти баланс между экономией ресурсов и производительностью системы.

---

## Ход работы

### Часть 1. Самовосстановление

#### Шаг 1. Проверяю чистоту окружения

Перед началом убеждаюсь, что старые контейнеры не мешают:

```bash
docker ps
```

<img width="1200" height="34" alt="image" src="https://github.com/user-attachments/assets/64bb5f11-dd6b-41f5-97e3-2279d855d2e2" />

Список пустой — можно начинать.

#### Шаг 2. Запускаю стек

```bash
docker compose up --build -d
```

Жду около минуты, пока все healthcheck'и пройдут. Проверяю статус:

```bash
docker compose ps
```

<img width="1466" height="222" alt="image" src="https://github.com/user-attachments/assets/83494185-bbc6-47d8-8b81-a5cc548de480" />

Все три контейнера на месте и работают.

#### Шаг 3. Проверяю, что сайт отвечает и данные на месте

```bash
curl http://localhost:8088/api/health
```

<img width="570" height="34" alt="image" src="https://github.com/user-attachments/assets/3ac30782-8457-4b10-ab88-9c86bb498b11" />

Возвращает `{"status":"ok"}`. В браузере вижу «Рыжика» — это моя точка отсчёта: всё работает, данные сохранены в томе.

> **Проблема с локальным PostgreSQL:** При попытке запустить проект параллельно в IntelliJ IDEA возникла ошибка `Connection refused`. Выяснилось, что я ранее остановила локальный PostgreSQL (`brew services stop postgresql@16`), чтобы он не конфликтовал с Docker. Пришлось запустить его обратно через `brew services start postgresql@16`, после чего IDE-версия проекта заработала. Это напоминание о том, что Docker и локальное окружение используют разные экземпляры базы данных.

#### Шаг 4. Тестирую механизмы остановки

Я пробовала несколько способов «убить» базу данных, чтобы найти тот, который корректно триггерит политику `restart: unless-stopped` на macOS.

**Попытка 1: `docker compose kill db`**

```bash
docker compose kill db
```

<img width="1112" height="54" alt="image" src="https://github.com/user-attachments/assets/e3990914-2044-49c2-b541-872ba5d4f172" />

Сразу проверяю healthcheck:

```bash
curl -v http://localhost:8088/api/health
```

<img width="1100" height="584" alt="image" src="https://github.com/user-attachments/assets/96a60199-e629-4a80-92be-e6e89401a76f" />

Получаю `HTTP/1.1 200 OK`. Это не доказывает восстановление — эндпоинт `/api/health` проверяет только доступность Ktor-сервера, но не подключение к БД, поэтому бэкенд продолжает отвечать «я жив», даже когда соединение с PostgreSQL разорвано.

Проверяю список контейнеров:

```bash
docker compose ps
```

<img width="1776" height="82" alt="image" src="https://github.com/user-attachments/assets/b2157644-5cd5-4cc7-8be9-d628ebfbc604" />

Контейнер `vet-db` отсутствует — он убит, но **не восстановился автоматически**. На macOS с Docker Desktop свежей версии политика `restart: unless-stopped` не срабатывает при внешнем `kill`, так как Compose воспринимает это как намеренную остановку пользователем.

**Попытка 2: `docker rm -f vet-db`**

Меняю политику на `restart: always` и пробую полное удаление:

```bash
docker rm -f vet-db
```

<img width="1022" height="32" alt="image" src="https://github.com/user-attachments/assets/6375c193-1c58-4b30-97d4-2e542931242a" />

Контейнер удалён, но снова **не восстановился**. Даже `restart: always` не помогает при ручном `docker rm -f` на этой платформе.

**Попытка 3: аварийная остановка изнутри контейнера (успешная!)**

Нашла способ, который обходит ограничение macOS. Останавливаю PostgreSQL **изнутри** контейнера с флагом немедленной остановки:

```bash
docker exec -u postgres vet-db pg_ctl stop -m immediate
```

Флаг `-m immediate` означает «остановить немедленно без корректного завершения транзакций» — это имитация настоящего аварийного сбоя. Для Docker это выглядит как «процесс внутри контейнера упал сам», а не «пользователь убил контейнер снаружи». Именно в этом случае `restart: unless-stopped` срабатывает корректно!

#### Шаг 5. Логи аварийного восстановления PostgreSQL

После успешного автовосстановления смотрю логи:

```bash
docker compose logs db --tail 15
```

<img width="1770" height="530" alt="image" src="https://github.com/user-attachments/assets/5b1225a3-2e48-4754-a6c6-11154c40bda3" />

Вижу ключевые строки:
-   `database system was interrupted; last known up at ...` — база была остановлена некорректно (имитация сбоя)
-   `database system was not properly shut down; automatic recovery in progress` — PostgreSQL сама запустила процедуру восстановления из WAL-логов
-   `database system is ready to accept connections` — восстановление завершено, healthcheck пройден

> **Что я поняла:** сами по себе логи не содержат слов `restart` или `depends_on`, но именно эти директивы из `docker-compose.yml` обеспечили такое поведение. Политика `restart: unless-stopped` автоматически подняла упавший контейнер, а `depends_on: condition: service_healthy` заставила бэкенд ждать, пока БД не сообщит о готовности. Без этой связки бэкенд мог бы стартовать раньше и упасть с ошибкой подключения.

---

### Часть 2. Лимиты под нагрузкой

#### Шаг 1. Устанавливаю инструмент для генерации нагрузки

```bash
brew install hey
```

<img width="1862" height="664" alt="image" src="https://github.com/user-attachments/assets/7136a22d-0cb4-4e41-8039-e9028da05242" />

`hey` — современная замена устаревшему `ab` (Apache Bench). Она умеет делать одновременные запросы и показывает подробную статистику по задержкам.

#### Шаг 2. Выставляю заведомо тесные лимиты

Останавливаю стек:

```bash
docker compose down
```

Открываю `docker-compose.yml` и добавляю всем трём сервисам одинаковые маленькие лимиты:

```yaml
deploy:
  resources:
    limits:
      cpus: '0.25'
      memory: 128M
```

Я специально ставлю такие тесные значения, чтобы быстро поймать проблему — либо OOM (нехватка памяти), либо CPU throttling (искусственное замедление процессора).

Запускаю стек заново:

```bash
docker compose up --build -d
```

<img width="1532" height="498" alt="image" src="https://github.com/user-attachments/assets/53687b70-30e7-4449-a907-4e58f628cf8c" />

Проверяю `docker compose ps` — все три контейнера running.

#### Шаг 3. Открываю два терминала

Мне нужно одновременно давать нагрузку и смотреть на потребление ресурсов.

**В первом терминале** запускаю мониторинг:

```bash
docker stats
```

**Во втором терминале** даю нагрузку:

```bash
hey -c 10 -n 500 http://localhost:8088/api/cats
```

Параметры: `-c 10` — 10 одновременных запросов, `-n 500` — всего 500 запросов.

Смотрю на таблицу `docker stats` до начала нагрузки:

<img width="1584" height="144" alt="image" src="https://github.com/user-attachments/assets/4e5f7704-b389-4309-9753-56fb9ae067b2" />

Все контейнеры потребляют минимум ресурсов.

А вот что происходит **под нагрузкой**:

<img width="1562" height="148" alt="image" src="https://github.com/user-attachments/assets/1159b813-7a70-4799-b975-75dc9a41a347" />

CPU backend и db упираются в лимит ~25% и не растут выше, хотя запросов много. Это и есть **CPU throttling** — Docker искусственно «душит» процессор.

#### Шаг 4. Анализирую вывод hey при тесных лимитах

Когда нагрузка заканчивается, во втором терминале появляется статистика:

<img width="1630" height="1208" alt="image" src="https://github.com/user-attachments/assets/e6fe6cbb-6dac-4eab-a346-74cb000b867b" />

Ключевые цифры:
-   **Requests/sec: 22.09** — сервис обрабатывает всего ~20 запросов в секунду
-   **Average: 0.4517 secs** — средний запрос идёт почти полсекунды
-   **Slowest: 2.0199 secs** — самый медленный запрос ждал 2 секунды
-   **[200] 500 responses** — все запросы успешные, OOM не было

> **Что произошло:** памяти (128M) хватило, контейнеры не умерли. Но лимит CPU в 0.25 ядра оказался слишком тесным. Когда приходит 10 одновременных запросов, Java-потоки встают в очередь и ждут, пока ОС выделит им квант процессорного времени. Отсюда рост задержки с нормальных 50мс до 450мс в среднем и 2 секунд в пике.

#### Шаг 5. Увеличиваю лимиты

Останавливаю стек:

```bash
docker compose down
```

Открываю `docker-compose.yml` и ставлю более комфортные значения:

| Сервис | CPU | Memory | Почему |
|--------|-----|--------|--------|
| db | 0.5 | 512M | PostgreSQL любит память для кеша страниц |
| backend | 0.5 | 512M | JVM + Ktor требуют минимум 256-300М для комфортной работы |
| frontend | 0.25 | 128M | Nginx почти не ест ресурсы, но запас нужен |

Запускаю снова:

```bash
docker compose up --build -d
```

Даю ту же нагрузку:

```bash
hey -c 10 -n 500 http://localhost:8088/api/cats
```

Смотрю на `docker stats` под нагрузкой:

<img width="1618" height="140" alt="image" src="https://github.com/user-attachments/assets/a9393729-a681-432c-bc33-9427a0e5c287" />

Теперь CPU backend показывает 44.63%, db — 44.95%. Оба не упираются в потолок (лимит был 0.5 = 50%), есть запас ~5%. Память используется комфортно: backend 23.86% от 512M, db всего 4.10%.

#### Шаг 6. Анализирую финальный вывод hey

<img width="1436" height="1208" alt="image" src="https://github.com/user-attachments/assets/dfafa93f-3f6e-462d-a423-b26350cce01f" />

Ключевые цифры теперь:
-   **Requests/sec: 71.24** — в 3.2 раза быстрее, чем при тесных лимитах
-   **Average: 0.1395 secs** — средняя задержка упала с 452мс до 140мс
-   **Slowest: 0.6922 secs** — пиковая задержка снизилась с 2с до 0.7с
-   **[200] 500 responses** — все запросы успешные

#### Шаг 7. Останавливаю стек

```bash
docker compose down
```

---

## Сравнение результатов

| Метрика | Тесные лимиты (0.25 CPU / 128M) | Стабильные лимиты | Улучшение |
|---------|--------------------------------|-------------------|-----------|
| Requests/sec | 22.09 | 71.24 | ×3.2 быстрее |
| Average latency | 0.45 сек | 0.14 сек | ×3.2 меньше задержка |
| Slowest request | 2.02 сек | 0.69 сек | Пиковые тормоза ушли |
| CPU backend | ~25% (упор в лимит) | 44.6% (есть запас) | Нет троттлинга |
| CPU db | ~25% (упор в лимит) | 45.0% (есть запас) | Нет троттлинга |

---

## Итоги

Изначально самовосстановление не работало, так как на macOS внешние команды `kill` и `rm -f` блокируют политику `restart`, но после анализа я выяснила, что надёжный способ имитации сбоя — аварийная остановка процесса внутри контейнера (`pg_ctl stop -m immediate`). Также эксперименты с лимитами показали, что слишком теские значения вызывают CPU throttling и замедляют сервис в 3 раза без его падения. В итоге я подобрала стабильные параметры: 512M/0.5 CPU для БД и бэкенда, 128M/0.25 CPU для фронтенда.
