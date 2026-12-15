#!/bin/bash

( cd $1 &&
docker compose down &&
(if test -f setup_before_up.sh; then
  ./setup_before_up.sh
fi) &&
docker compose up -d --remove-orphans &&
(if test -f setup_after_up.sh; then
  ./setup_after_up.sh
fi) &&
docker compose logs -f
)
