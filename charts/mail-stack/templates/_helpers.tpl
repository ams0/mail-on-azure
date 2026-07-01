{{/* Chart name (overridable). */}}
{{- define "mail-stack.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" -}}
{{- end -}}

{{/* Fully qualified app name. */}}
{{- define "mail-stack.fullname" -}}
{{- if .Values.fullnameOverride -}}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name (include "mail-stack.name" .) | trunc 63 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/* Common labels. */}}
{{- define "mail-stack.labels" -}}
helm.sh/chart: {{ printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/part-of: mail-stack
{{- end -}}

{{/* Stalwart selector labels. */}}
{{- define "mail-stack.stalwart.selectorLabels" -}}
app.kubernetes.io/name: {{ include "mail-stack.name" . }}
app.kubernetes.io/component: stalwart
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/* Cypht selector labels. */}}
{{- define "mail-stack.cypht.selectorLabels" -}}
app.kubernetes.io/name: {{ include "mail-stack.name" . }}
app.kubernetes.io/component: cypht
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end -}}

{{/* Name of the Secret holding STALWART_RECOVERY_ADMIN. */}}
{{- define "mail-stack.recoveryAdmin.secretName" -}}
{{- if .Values.stalwart.recoveryAdmin.existingSecret -}}
{{- .Values.stalwart.recoveryAdmin.existingSecret -}}
{{- else -}}
{{- printf "%s-recovery-admin" (include "mail-stack.fullname" .) -}}
{{- end -}}
{{- end -}}
