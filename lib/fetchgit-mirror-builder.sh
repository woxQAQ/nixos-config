source "$NIX_ATTRS_SH_FILE"

echo "exporting $url (rev $rev) into $out"

runHook preFetch

if [ -n "$gitConfigFile" ]; then
  echo "using GIT_CONFIG_GLOBAL=$gitConfigFile"
  export GIT_CONFIG_GLOBAL="$gitConfigFile"
fi

success=
for prefix in "${githubMirrorPrefixes[@]}" ""; do
  rm -rf "$out"

  if (
    if [ -n "$prefix" ]; then
      count="${GIT_CONFIG_COUNT:-0}"
      i=0
      while [ "$i" -lt "$count" ]; do
        keyVar="GIT_CONFIG_KEY_${i}"
        key="${!keyVar-}"
        if [[ "$key" == url.https://github.com/.* ]]; then
          export "${keyVar}=url.${prefix}https://github.com/${key#url.https://github.com/}"
        fi
        i=$((i + 1))
      done

      export "GIT_CONFIG_KEY_${count}=url.${prefix}https://github.com/.insteadOf"
      export "GIT_CONFIG_VALUE_${count}=https://github.com/"
      count=$((count + 1))

      export "GIT_CONFIG_KEY_${count}=http.lowSpeedLimit"
      export "GIT_CONFIG_VALUE_${count}=1000"
      count=$((count + 1))

      export "GIT_CONFIG_KEY_${count}=http.lowSpeedTime"
      export "GIT_CONFIG_VALUE_${count}=30"
      count=$((count + 1))

      export "GIT_CONFIG_COUNT=${count}"
      echo "trying git mirror ${prefix} for $url"
    else
      echo "trying direct upstream for $url"
    fi

    exec "$SHELL" "$fetcher" --builder --url "$url" --out "$out" --rev "$rev" --name "$name" \
      ${leaveDotGit:+--leave-dotGit} \
      ${fetchLFS:+--fetch-lfs} \
      ${deepClone:+--deepClone} \
      ${fetchSubmodules:+--fetch-submodules} \
      ${fetchTags:+--fetch-tags} \
      ${sparseCheckoutText:+--sparse-checkout "$sparseCheckoutText"} \
      ${nonConeMode:+--non-cone-mode} \
      ${branchName:+--branch-name "$branchName"} \
      ${rootDir:+--root-dir "$rootDir"}
  ); then
    success=1
    break
  fi
done

if [ -z "$success" ]; then
  echo "error: cannot fetch $url (rev $rev) from any mirror or upstream" >&2
  exit 1
fi

runHook postFetch
