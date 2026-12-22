#!/bin/bash
# usage: ./rollback.sh <image-tag>
TAG=$1
docker rm -f vet-backend 2>/dev/null
docker run -d --name vet-backend --network vet-net -p 8080:8080 \
  -e DB_URL=jdbc:postgresql://vet-db:5432/vet_clinic \
  -e DB_USER=vet_user -e DB_PASSWORD=vet_password \
  snowweed/vet-backend:$TAG
sleep 10
curl -fsS http://localhost:8080/api/health && echo " <- ROLLED BACK OK"
