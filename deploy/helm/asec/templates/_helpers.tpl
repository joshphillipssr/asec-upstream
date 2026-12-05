{{/* Release-scoped base name for every object. 40 characters leave room for
     the suffixes and for the admission policy names. */}}
{{- define "asec.fullname" -}}
{{- if contains .Chart.Name .Release.Name -}}
{{- .Release.Name | trunc 40 | trimSuffix "-" -}}
{{- else -}}
{{- printf "%s-%s" .Release.Name .Chart.Name | trunc 40 | trimSuffix "-" -}}
{{- end -}}
{{- end -}}

{{/* Selector labels of one component: include "asec.selector" (list . "panel").
     They never change, so Deployment and StatefulSet selectors stay valid on upgrade. */}}
{{- define "asec.selector" -}}
{{- $root := index . 0 -}}
app.kubernetes.io/name: {{ $root.Chart.Name }}
app.kubernetes.io/instance: {{ $root.Release.Name }}
app.kubernetes.io/component: {{ index . 1 }}
{{- end -}}

{{/* All labels of one component: include "asec.labels" (list . "panel"). */}}
{{- define "asec.labels" -}}
{{- $root := index . 0 -}}
{{ include "asec.selector" . }}
{{- with $root.Values.images.tag }}
app.kubernetes.io/version: {{ . | quote }}
{{- end }}
app.kubernetes.io/part-of: asec
app.kubernetes.io/managed-by: {{ $root.Release.Service }}
helm.sh/chart: {{ printf "%s-%s" $root.Chart.Name $root.Chart.Version | replace "+" "_" }}
{{- end -}}

{{/* Image reference: include "asec.image" (list . .Values.images.runner). The
     tag comes from the image or from images.tag; a digest pins it instead. The
     runner images of 0.7.1 and older have no Kubernetes backend, so there is no
     default tag. */}}
{{- define "asec.image" -}}
{{- $root := index . 0 -}}
{{- $img := index . 1 -}}
{{- if $img.digest -}}
{{- printf "%s@%s" $img.repository $img.digest -}}
{{- else -}}
{{- $msg := printf "%s needs a tag: set images.tag to an ASEC release with the Kubernetes sandbox backend (after 0.7.1), or a tag or digest for this image" $img.repository -}}
{{- printf "%s:%s" $img.repository (required $msg ($img.tag | default $root.Values.images.tag)) -}}
{{- end -}}
{{- end -}}

{{- define "asec.secretName" -}}
{{- required "existingSecret is required: create a Secret with POSTGRES_PASSWORD and ASEC_RUNNER_TOKEN (see values.yaml) and set its name" .Values.existingSecret -}}
{{- end -}}

{{- define "asec.dataClaim" -}}
{{- .Values.persistence.data.existingClaim | default (printf "%s-data" (include "asec.fullname" .)) -}}
{{- end -}}

{{- define "asec.keysClaim" -}}
{{- .Values.persistence.keys.existingClaim | default (printf "%s-keys" (include "asec.fullname" .)) -}}
{{- end -}}

{{- define "asec.sandboxClaim" -}}
{{- .Values.persistence.sandbox.existingClaim | default (printf "%s-sandbox" (include "asec.fullname" .)) -}}
{{- end -}}

{{/* Non-empty when the sandbox volume is ReadWriteOnce: the panel, the runner
     and every task pod must then run on one node. */}}
{{- define "asec.pinToNode" -}}
{{- if eq .Values.persistence.sandbox.accessMode "ReadWriteOnce" -}}true{{- end -}}
{{- end -}}

{{/* ASEC_KUBE_CLUSTER_CIDRS: sandbox.clusterCIDRs plus the API server addresses,
     which on managed clusters often lie outside the node range. */}}
{{- define "asec.clusterCIDRs" -}}
{{- $c := .Values.sandbox.clusterCIDRs -}}
{{- $a := .Values.networkPolicy.apiServerCIDRs -}}
{{- if and $a (not $c) -}}
{{- fail "networkPolicy.apiServerCIDRs are also added to the runner's cluster ranges: set sandbox.clusterCIDRs (pod, service and node CIDRs) too" -}}
{{- end -}}
{{- join "," (uniq (concat $c $a)) -}}
{{- end -}}

{{/* NetworkPolicy egress rule to the cluster DNS pods. */}}
{{- define "asec.dnsEgress" -}}
- to:
    - namespaceSelector:
        matchLabels:
          kubernetes.io/metadata.name: {{ .Values.sandbox.dns.namespace }}
      podSelector:
        matchLabels:
          {{- toYaml .Values.sandbox.dns.podLabels | nindent 10 }}
  ports:
    - protocol: UDP
      port: 53
    - protocol: TCP
      port: 53
{{- end -}}

{{/* imagePullSecrets of the chart's own pods; task pods never get one. */}}
{{- define "asec.pullSecrets" -}}
{{- with .Values.images.pullSecrets -}}
imagePullSecrets:
{{- range . }}
  - name: {{ . }}
{{- end }}
{{- end -}}
{{- end -}}

{{/* A list of strings and a string map as CEL literals. The schema keeps
     quotes out of the values. */}}
{{- define "asec.celList" -}}
['{{ join "', '" . }}']
{{- end -}}

{{- define "asec.celMap" -}}
{{- $l := list -}}
{{- range $k, $v := . -}}{{- $l = append $l (printf "'%s': '%s'" $k $v) -}}{{- end -}}
{{ "{" }}{{ join ", " $l }}{{ "}" }}
{{- end -}}
