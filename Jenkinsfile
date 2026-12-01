def appname = "docker-pj"
def repo = "amirtoledano"
def appimage = "${repo}/${appname}"
def apptag = ""   // set in 'Calc Version': latest VERSION label on Docker Hub + 1

podTemplate(containers: [
      containerTemplate(name: 'jnlp', image: 'jenkins/inbound-agent', ttyEnabled: true),
      containerTemplate(name: 'docker', image: 'docker:dind', ttyEnabled: true, privileged: true),
      containerTemplate(name: 'trivy', image: 'aquasec/trivy:latest', command: 'cat', ttyEnabled: true),
      containerTemplate(name: 'helm', image: 'alpine/helm:latest', command: 'cat', ttyEnabled: true)
  ])
  {
    node(POD_LABEL) {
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
                echo "New image version: ${apptag}"
            }
        }

        parallel(
            'FS Scan': {
                stage('FS Scan') {
                    container('trivy') {
                        echo "Running Trivy File System scan..."
                        sh "trivy fs ."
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
                sh "trivy image --input image.tar"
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

        stage('Deploy') {
            container('helm') {
                echo "Generating Helm template..."
                sh "helm template ${appname} ./helmchart > ${appname}.yaml"
                sh "ls -l ${appname}.yaml"
            }
        }

        stage('Update GitOps') {
            withCredentials([usernamePassword(credentialsId: 'github-creds', usernameVariable: 'GIT_USER', passwordVariable: 'GIT_TOKEN')]) {
              withEnv(["APP_VERSION=${apptag}"]) {
                container('jnlp') {
                    echo "Cloning GitOps repo and setting image tag to ${apptag}..."
                    sh '''
                        rm -rf gitops
                        git clone https://$GIT_USER:$GIT_TOKEN@github.com/AmirToledano/gitops.git gitops
                        for ENV in dev qa prd; do
                            sed -i 's/tag: .*/tag: "'"$APP_VERSION"'"/' gitops/docker-pj/helmchart/env/$ENV/values.yaml
                        done
                    '''
                }
                container('helm') {
                    echo "Validating Helm values for each environment..."
                    sh '''
                        for ENV in dev qa prd; do
                            helm template docker-pj gitops/docker-pj/helmchart -f gitops/docker-pj/helmchart/env/$ENV/values.yaml > /dev/null
                            echo "$ENV: OK"
                        done
                    '''
                }
                container('jnlp') {
                    echo "Pushing new tag to GitOps repo..."
                    sh '''
                        cd gitops
                        git config user.name "Jenkins"
                        git config user.email "jenkins@docker-pj.local"
                        git add docker-pj/helmchart/env/
                        git commit -m "docker-pj: update image tag to $APP_VERSION [skip ci]" || echo "Nothing to commit"
                        git push https://$GIT_USER:$GIT_TOKEN@github.com/AmirToledano/gitops.git HEAD:main
                    '''
                }
              }
            }
        }
    }
}
