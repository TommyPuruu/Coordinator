#!/bin/zsh
# Tutti i test: si compila una volta, poi i gruppi indipendenti girano insieme. Le prestazioni si misurano da sole, alla fine.
cd "${0:A:h}" && source Tools/env.sh
LOGS=build.noindex/test-logs; mkdir -p $LOGS
SKIP_GENERATE=1 ./build.sh build-for-testing > $LOGS/build.log || { grep "error:" $LOGS/build.log; exit 1; }
RUN=(build.noindex/DerivedData/Build/Products/*.xctestrun(om[1]))
part() {
  local name=$1; shift
  xcodebuild test-without-building -xctestrun $RUN -destination "platform=macOS,arch=arm64" -derivedDataPath build.noindex/Tests-$name "$@" > $LOGS/$name.log 2>&1
  local ok=$?
  echo "$name: $(grep -E '^\s+Executed' $LOGS/$name.log | tail -1 | xargs)"
  grep -E "error:|Restarting after|Testing failed" $LOGS/$name.log | sort -u
  return $ok
}
T=CoordinatorTests; FAIL=0
part testo -only-testing:$T/UndoTests -only-testing:$T/CoordinatorTests & A=$!
# Chi non è nominato altrove finisce qui: un file di test nuovo non resta escluso.
part resto -skip-testing:$T/UndoTests -skip-testing:$T/CoordinatorTests -skip-testing:$T/PerformanceTests & B=$!
wait $A || FAIL=1; wait $B || FAIL=1
part prestazioni -only-testing:$T/PerformanceTests || FAIL=1
exit $FAIL
