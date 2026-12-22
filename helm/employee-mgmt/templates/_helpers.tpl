{{/*
Common labels for the metadata of every object in this chart.
Not used on pod templates or selectors: a selector can't change after creation,
and a pod-template change restarts the pods.
Use: {{- include "employee-mgmt.labels" . | nindent 4 }}
*/}}
{{- define "employee-mgmt.labels" -}}
app.kubernetes.io/part-of: {{ .Chart.Name }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version }}
{{- end }}

{{/*
sha256 of the data in one of this chart's ConfigMap templates. Put on a pod
template: when the ConfigMap data changes, the pods roll and read the new env.
Only .data is hashed, so a chart version bump alone restarts nothing.
Use: {{ include "employee-mgmt.configChecksum" (list . "configmap.yaml") }}
*/}}
{{- define "employee-mgmt.configChecksum" -}}
{{- $root := index . 0 -}}
{{- $file := index . 1 -}}
{{- $configMap := include (print $root.Template.BasePath "/" $file) $root | fromYaml -}}
{{- $configMap.data | toYaml | sha256sum -}}
{{- end }}

{{/*
Full image reference for an app image. One tag for both images: CI builds
backend and frontend from the same commit.
Use: {{ include "employee-mgmt.image" (list . .Values.image.backend) }}
*/}}
{{- define "employee-mgmt.image" -}}
{{- $root := index . 0 -}}
{{- $repo := index . 1 -}}
{{- printf "%s:%s" $repo $root.Values.image.tag -}}
{{- end }}
