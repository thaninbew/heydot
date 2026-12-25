# Sourced from the repository root by the dependency fetcher and the app assembly script.
model_constant() { sed -n "s/.*static let $1 = \"\(.*\)\"$/\1/p" Sources/WakeEngine/Tokenizer.swift; }
MODEL=$(model_constant name)
MODEL_STEM=$(model_constant stem)
[[ -n $MODEL && -n $MODEL_STEM ]] || { echo "ModelFiles.name or .stem not found in Sources/WakeEngine/Tokenizer.swift" >&2; exit 1; }
MODEL_FILES=(tokens.txt bpe.model {encoder,decoder,joiner}-"$MODEL_STEM")

has_model_files() {
  local file
  for file in "${MODEL_FILES[@]}"; do
    [[ -s "$1/$file" ]] || return 1
  done
}
