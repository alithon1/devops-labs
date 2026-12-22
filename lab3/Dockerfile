
# ЭТАП 1. СБОРКА ПРИЛОЖЕНИЯ
FROM gradle:8.14.3-jdk21 AS builder

WORKDIR /home/gradle/project

# Сначала копируем только файлы Gradle
COPY --chown=gradle:gradle gradlew settings.gradle.kts build.gradle.kts ./
COPY --chown=gradle:gradle gradle ./gradle

RUN chown -R gradle:gradle /home/gradle/project

RUN chmod +x gradlew 

USER gradle

# Загружаем зависимости отдельным слоем
RUN ./gradlew dependencies --no-daemon

# Теперь копируем исходный код
COPY --chown=gradle:gradle src ./src

# Собираем приложение
RUN ./gradlew buildFatJar --no-daemon


# ЭТАП 2. ЗАПУСК ПРИЛОЖЕНИЯ
FROM eclipse-temurin:21-jre-alpine

# Обновляем все пакеты ОС до фикс-версий (busybox, openssl, sqlite и др.)
RUN apk update && apk upgrade --no-cache

# curl для HEALTHCHECK (на alpine ставится через apk, --no-cache не оставляет мусора)
RUN apk add --no-cache curl

# Пользователь без root (на alpine свои утилиты addgroup/adduser)
RUN addgroup -S app \
    && adduser -S -G app -h /app -s /sbin/nologin app \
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

