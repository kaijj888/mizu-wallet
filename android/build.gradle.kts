allprojects {
    repositories {
        // 国内网络直连 dl.google.com / repo1.maven.org 经常几十 KB/s 甚至超时，
        // 一次 assembleRelease 会卡在依赖解析上一二十分钟。阿里云镜像放在最前面，
        // 原始仓库保留在后面兜底（镜像缺包时仍能回源，不会直接失败）。
        maven { url = uri("https://maven.aliyun.com/repository/google/") }
        maven { url = uri("https://maven.aliyun.com/repository/public/") }
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
