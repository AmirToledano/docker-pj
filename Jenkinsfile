// docker-pj CI/CD:
//   checkout -> version -> lint + scan + build (parallel) -> image scan -> push to Docker Hub
//   -> render the Helm chart into the gitops repo: systems/<department>/<env>/<appname>.yaml
// ArgoCD (gitops repo, ApplicationSet/systems-manifests.yaml) deploys that file to the cluster.

properties([
    parameters([
        choice(name: 'ENV', choices: ['dev', 'qa', 'prd'],
               description: 'Every commit deploys to dev automatically. qa/prd: a person picks them here with "Build with Parameters".')
    ]),
    // Poll SCM is set here, in code. properties() replaces the job's settings,
    // so a trigger that is only set in the job UI would be removed.
    pipelineTriggers([pollSCM('H/5 * * * *')]),
    // One build at a time: two builds pushing to the gitops repo together would conflict
    disableConcurrentBuilds()
])

def appname    = "docker-pj"
def repo       = "amirtoledano"                 // Docker Hub user
def appimage   = "${repo}/${appname}"
def apptag     = ""                             // set in 'Calc Version': latest VERSION label on Docker Hub + 1
def department = "finance"                      // gitops folder AND Kubernetes namespace
def envName    = params.ENV ?: 'dev'            // the very first run has no parameters yet -> dev
def gitopsRepo = "github.com/AmirToledano/gitops.git"
def gitopsFile = "systems/${department}/${envName}/${appname}.yaml"

podTemplate(containers: [
      containerTemplate(name: 'jnlp', image: 'jenkins/inbound-agent', ttyEnabled: true),
      containerTemplate(name: 'docker', image: 'docker:27-dind', ttyEnabled: true, privileged: true),
      containerTemplate(name: 'trivy', image: 'aquasec/trivy:latest', command: 'cat', ttyEnabled: true),
      containerTemplate(name: 'helm', image: 'alpine/helm:3.16.3', command: 'cat', ttyEnabled: true),
      containerTemplate(name: 'python', image: 'python:3.12-slim', command: 'cat', ttyEnabled: true)
  ])
  {
    node(POD_LABEL) {
      try {
        stage('checkout') {
            container('jnlp') {
              sh '/usr/bin/git config --global http.sslVerify false'
              checkout scm
            }
        }

        stage('Calc Version') {
            container('docker') {
                echo "Waiting for Docker daemon to start..."
                sh 'until docker info > /dev/null 2>&1; do sleep 1; done'

                // Read the VERSION label of the newest image on Docker Hub and add 1.
                // No image yet / no label -> start from 1.
                // The while-loop never reuses a tag that already exists on Docker Hub,
                // so a published version is never overwritten.
                apptag = sh(returnStdout: true, script: """
                    CURRENT=\$(docker pull -q ${appimage}:latest > /dev/null 2>&1 && docker inspect --format '{{ index .Config.Labels "VERSION" }}' ${appimage}:latest)
                    CURRENT=\$(echo "\$CURRENT" | tr -cd '0-9')
                    NEXT=\$(( \${CURRENT:-0} + 1 ))
                    while docker manifest inspect ${appimage}:\$NEXT > /dev/null 2>&1; do NEXT=\$(( NEXT + 1 )); done
                    echo \$NEXT
                """).trim()
                echo "New image version: ${apptag} (target: ${department}/${envName})"
            }
        }

        parallel(
            'FS Scan': {
                stage('FS Scan') {
                    container('trivy') {
                        echo "Running Trivy File System scan..."
                        // Quality gate: fail on HIGH/CRITICAL vulnerabilities that have a fix.
                        // --timeout 15m: the first scan downloads the vulnerability DB (~140 MB).
                        sh "trivy fs --timeout 15m --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 ."
                    }
                }
            },
            'Lint': {
                stage('Lint') {
                    container('python') {
                        echo "Running flake8 on the Python code..."
                        sh "pip install --quiet flake8 && flake8 --max-line-length 120 app.py"
                    }
                }
            },
            'Build': {
                stage('Build Image') {
                    container('docker') {
                        echo "Building docker image ${appimage}:${apptag}..."
                        // One build, two tags: the version tag and latest
                        sh "docker build --build-arg VERSION=${apptag} -t ${appimage}:${apptag} -t ${appimage}:latest ."

                        echo "Saving image to tarball for scanning..."
                        sh "docker save -o image.tar ${appimage}:${apptag}"
                    }
                }
            }
        )

        stage('Image Scan') {
            container('trivy') {
                echo "Running Trivy Image scan..."
                // Quality gate: a HIGH/CRITICAL vulnerability that has a fix stops the build here,
                // so a vulnerable image is never pushed.
                sh "trivy image --timeout 15m --input image.tar --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1"
            }
        }

        // Smoke test: run the new image and call /health before it is pushed.
        // An image that does not start never reaches Docker Hub or gitops.
        stage('Smoke Test') {
            container('docker') {
                sh """
                    docker rm -f smoke > /dev/null 2>&1 || true
                    docker run -d --name smoke ${appimage}:${apptag}
                    for i in \$(seq 1 15); do
                        if docker exec smoke python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8080/health')"; then
                            echo "Smoke test passed: /health answered"
                            docker rm -f smoke
                            exit 0
                        fi
                        sleep 2
                    done
                    echo "Smoke test FAILED: /health did not answer"
                    docker logs smoke
                    docker rm -f smoke
                    exit 1
                """
            }
        }

        stage('push') {
            container('docker') {
              echo "Pushing docker image to DockerHub..."
              withCredentials([usernamePassword(credentialsId: 'dockerhub-creds', passwordVariable: 'DOCKER_PASSWORD', usernameVariable: 'DOCKER_USERNAME')]) {
                  sh "echo \$DOCKER_PASSWORD | docker login -u \$DOCKER_USERNAME --password-stdin"
                  sh "docker push ${appimage}:${apptag}"
                  sh "docker push ${appimage}:latest"
              }
            }
        }

        // GitOps: Jenkins never touches the cluster. It writes the rendered manifests
        // to the gitops repo, and ArgoCD (inside the cluster) pulls them from there.
        stage('Deploy (GitOps)') {
            withCredentials([usernamePassword(credentialsId: 'github-creds', usernameVariable: 'GIT_USER', passwordVariable: 'GIT_TOKEN')]) {
                // 1. jnlp has git: clone the gitops repo
                container('jnlp') {
                    echo "Cloning the gitops repo..."
                    sh """
                        rm -rf gitops
                        git clone https://\$GIT_USER:\$GIT_TOKEN@${gitopsRepo} gitops
                        mkdir -p gitops/systems/${department}/${envName}
                    """
                }
                // 2. helm container: render the chart with this environment's values + the new tag.
                //    The output is plain Kubernetes YAML (Deployment, Service, Ingress, ConfigMap).
                container('helm') {
                    echo "Rendering the chart for ${envName} into ${gitopsFile}..."
                    sh """
                        helm template ${appname} ./helmchart \\
                            -f ./helmchart/values-${envName}.yaml \\
                            --set image.tag=${apptag} \\
                            > gitops/${gitopsFile}
                    """
                }
                // 3. jnlp: commit + push only that one file
                container('jnlp') {
                    echo "Pushing ${gitopsFile} to the gitops repo..."
                    sh """
                        cd gitops
                        git config user.name "Jenkins"
                        git config user.email "jenkins@docker-pj.local"
                        git add ${gitopsFile}
                        if git diff --cached --quiet; then
                            echo "No changes in ${gitopsFile} - nothing to deploy"
                            exit 0
                        fi
                        git commit -m "Deploy ${appimage}:${apptag} to ${department}/${envName} [skip ci]"
                        git push origin HEAD:main
                    """
                }
            }
        }

        notifySlack('good', "docker-pj build #${env.BUILD_NUMBER} OK: image ${appimage}:${apptag} deployed to ${department}/${envName}")
      } catch (err) {
        notifySlack('danger', "docker-pj build #${env.BUILD_NUMBER} FAILED: ${env.BUILD_URL}console")
        throw err   // keep the build red
      }
    }
}

// Slack message at the end of every build: green on success, red on failure.
// The webhook URL is a Jenkins credential (Secret text, id "slack-webhook"), never in the code.
// If it is missing, the build still passes - Slack is a notification, not a gate.
def notifySlack(String color, String text) {
    try {
        withCredentials([string(credentialsId: 'slack-webhook', variable: 'SLACK_URL')]) {
            container('jnlp') {
                sh """curl -sf -X POST -H 'Content-type: application/json' --data '{"attachments":[{"color":"${color}","text":"${text}"}]}' "\$SLACK_URL" """
            }
        }
    } catch (e) {
        echo "Slack notification skipped: ${e}"
    }
}
