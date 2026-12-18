#!/bin/bash

url=${ES_URL:-$ES_PROD6}
tmp_dir=${TMP:-"./tmp"}
options='--fail --silent'
if [[ "$2" == "-v" ]]; then
    options=''
fi

elastic() {
    echo "curl -k $options -Hcontent-type:application/json $url$@" 1>&2
    curl -k $options -Hcontent-type:application/json $url$@
}

elastic $@
