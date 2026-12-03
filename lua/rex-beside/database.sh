#!/bin/sh
# Opens a PostgreSQL database in the leaf reader without its URL in any
# command's arguments, where ps would show the password.
#
# Usage: database.sh FILE LEAF
#   FILE holds the URL on its first line and PGPASSWORD (or nothing) on
#   its second. It is read and deleted before leaf starts.
file=$1 leaf=$2
DATABASE_URL='' pw=''
if [ ! -r "$file" ]; then
    echo "beside: no database URL in $file (each is read once, then removed); run beside view again" >&2
    exit 1
fi
{
    IFS= read -r DATABASE_URL
    IFS= read -r pw
} <"$file"
rm -f "$file"
if [ -z "$DATABASE_URL" ]; then
    echo "beside: $file held no database URL; run beside view again" >&2
    exit 1
fi
export DATABASE_URL
if [ -n "$pw" ]; then
    PGPASSWORD=$pw
    export PGPASSWORD
fi
exec "$leaf" open --database-url
